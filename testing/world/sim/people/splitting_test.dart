import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/ferry.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/splitting.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/well.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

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

/// The world of [preset] and [seed] once its people came and lived a year
/// at the camp they came to: none moving and none to move soon for food.
World _settled(Preset preset, int seed) {
  final w = _arrived(preset, seed);
  for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
    _step(w);
    final t = w.people.tribe!;
    if (!t.moving && t.moveRest > Nature.secondsPerYear / 2) break;
  }
  return w;
}

/// One step of nature and of the people of [w].
void _step(World w) {
  for (var k = 0; k < Nature.ticksPerStep; k++) {
    w.step();
  }
}

/// [w] read back from its JSON, as from disk.
World _copy(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// [w] read back from its JSON, its people never dividing; their food
/// read at once, as [World.fromJson] reads it.
World _noSplits(World w) {
  final c = _copy(w);
  c.people = People.fromJson(
    jsonDecode(jsonEncode(w.people.toJson())) as Map<String, Object?>,
    w.seed,
    cells: w.land.size * w.land.size,
    splits: false,
  );
  c.people.foodOf(c);
  return c;
}

/// The cells from [a] to [b] of a map [size] across, along the farther
/// axis.
int _apart(int a, int b, int size) =>
    math.max((a % size - b % size).abs(), (a ~/ size - b ~/ size).abs());

/// What [t] of [w] may eat round [cell], of the seen land.
double _foodAt(World w, Tribe t, int cell) => t.foodAround(
  cell,
  w.people.mapOf(w),
  w.people.foodOf(w)!,
  seen: w.people.fog!.isSeen,
);

/// The people of [w]'s tribe made [women] grown women, [men] grown men
/// and [children] children at its camp, each of an age of their own.
void _people(World w, {int women = 10, int men = 10, int children = 10}) {
  final t = w.people.tribe!;
  final size = w.land.size;
  final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
  Person one(String name, {required bool female, required double age}) =>
      Person(
        id: w.people.nextId++,
        name: name,
        female: female,
        age: age,
        life: 60,
        x: x,
        y: y,
      );
  t.people
    ..clear()
    ..addAll([
      for (var k = 0; k < women; k++) one('Ая$k', female: true, age: 16.0 + k),
      for (var k = 0; k < men; k++) one('Бор$k', female: false, age: 17.0 + k),
      for (var k = 0; k < children; k++)
        one('Ли$k', female: k.isEven, age: 1.0 + k),
    ]);
}

/// Cuts the food round the camp of [w]'s tribe to [years] of what it eats,
/// as the end of the year counts it: in spring, the eggs laid anew with
/// it, the rest cut evenly.
void _cutFood(World w, double years) {
  final t = w.people.tribe!;
  final m = w.people.mapOf(w), size = m.size;
  final food = w.people.foodOf(w)!..spring = true;
  final want = years * t.people.length * Nature.secondsPerYear;
  final laid = _eggsLaid(w);
  var now = 0.0;
  for (var i = 0; i < size * size; i++) {
    if (_apart(i, t.camp, size) > Tribe.foodRound) continue;
    if (m.walk[i] && m.pieces.id[i] == m.pieces.id[t.camp]) {
      now += food.of(Food.eggs, i) * Food.eggs.worth;
    }
  }
  final share = (want - laid) / (_foodAt(w, t, t.camp) - now);
  expect(share, inExclusiveRange(0, 1), reason: 'food round the camp');
  for (var i = 0; i < size * size; i++) {
    if (_apart(i, t.camp, size) > Tribe.foodRound) continue;
    for (final f in Food.values) {
      if (f.stocked && f != Food.eggs) {
        food.take(f, i, food.of(f, i) * (1 - share));
      }
    }
  }
}

/// The eggs laid round the camp of [w]'s tribe with the year, in seconds
/// of being fed.
double _eggsLaid(World w) {
  final t = w.people.tribe!;
  final m = w.people.mapOf(w), size = m.size, food = w.people.foodOf(w)!;
  var laid = 0.0;
  for (var i = 0; i < size * size; i++) {
    if (_apart(i, t.camp, size) > Tribe.foodRound) continue;
    if (m.walk[i] && m.pieces.id[i] == m.pieces.id[t.camp]) {
      laid += food.most(Food.eggs, i) * Food.eggs.worth;
    }
  }
  return laid;
}

/// Covers the land of [w] [from] cells or more off the camp of its tribe
/// as not seen.
void _unseenFar(World w, int from) {
  final t = w.people.tribe!, size = w.land.size, fog = w.people.fog!;
  for (var i = 0; i < size * size; i++) {
    if (_apart(i, t.camp, size) >= from) fog.seen[i] = 0;
  }
}

/// Jungle, seed 3, settled, all its land seen, a step before a year ends:
/// its tribe of 30, ten grown women, ten grown men and ten children, that
/// came long enough ago to split and bears no more children for now. The
/// next step ends the year.
World _grown() {
  final w = _settled(Preset.jungle, 3);
  final year = w.year!;
  while (w.year == year) {
    _step(w);
  }
  for (var k = 0; k < Nature.stepsPerYear - 1; k++) {
    _step(w);
  }
  final fog = w.people.fog!;
  fog.seen.fillRange(0, fog.seen.length, 1);
  _people(w);
  final t = w.people.tribe!;
  // Fed on few steps of late: no child is born at the end of the year.
  for (var k = 0; k < 4 * Nature.stepsPerYear; k++) {
    t.countStep(fed: false);
  }
  // Come long enough ago to split.
  t.lastSplit -= People.splitAgain;
  return w;
}

/// The world of [_grown], made once.
World? _grownOnce;

/// [_grown] read back: a world of its own for each case, which may change
/// its food before the step that ends the year.
World _grownCopy() => _copy(_grownOnce ??= _grown());

/// [_grown] read back, its camp's food cut to [years] of the tribe's: two
/// by default, and it is crowded.
World _crowded({double years = 2}) {
  final w = _grownCopy();
  _cutFood(w, years);
  return w;
}

/// The cell of [w] where people drink with the most food round it that
/// its tribe may camp on.
int _richest(World w) {
  final t = w.people.tribe!, m = w.people.mapOf(w);
  final drink = w.people.drinkOf(w).steps, ways = m.waysTo(t.camp);
  var best = -1, most = 0.0;
  for (var i = 0; i < m.walk.length; i++) {
    if (!m.walk[i] || drink[i] != 0 || ways[i] >= NatureMap.unreached) continue;
    if (m.land.water[i] != Water.none) continue;
    final f = _foodAt(w, t, i);
    if (f > most) {
      most = f;
      best = i;
    }
  }
  return best;
}

/// The year of [w] ended in the next step: [_step] once, its new chronicle
/// lines told.
List<ChronicleEntry> _endYear(World w) {
  final before = w.chronicle.entries.length;
  final year = w.year;
  _step(w);
  expect(w.year, isNot(year), reason: 'the year ended');
  return w.chronicle.entries.sublist(before);
}

void main() {
  _rafts();
  test('who leaves: a third, of every sort, of every age', () {
    final w = _crowded();
    final t = w.people.tribe!;
    final out = leavers(t);
    expect(out, hasLength(10));
    final women = out.where((p) => p.female && !p.child).length;
    final men = out.where((p) => !p.female && !p.child).length;
    final children = out.where((p) => p.child).length;
    expect([women, men, children], [4, 3, 3]);
    // Of the women by age, 16 to 25, the second, the fourth, the seventh
    // and the ninth.
    expect(
      [
        for (final p in out)
          if (p.female && !p.child) p.age,
      ],
      [17.0, 19.0, 22.0, 24.0],
    );
    // In the order of the tribe.
    final ids = [for (final p in out) p.id];
    expect(ids, [...ids]..sort());
    // Nothing is drawn.
    expect(w.people.random.state, _crowded().people.random.state);
  });

  test('who leaves: none where six would not leave and six stay', () {
    final w = _crowded();
    final t = w.people.tribe!;
    _people(w, women: 4, men: 4, children: 3);
    expect(leavers(t), isEmpty, reason: '11: five would stay');
    _people(w, women: 4, men: 4, children: 4);
    expect(leavers(t), hasLength(6), reason: '12: six and six');
    _people(w, women: 0, men: 12, children: 12);
    expect(leavers(t), isEmpty, reason: 'no woman');
    _people(w, women: 12, men: 0, children: 12);
    expect(leavers(t), isEmpty, reason: 'no man');
    // Few are free to go: the children cannot make up the count alone.
    _people(w, women: 2, men: 2, children: 26);
    for (final p in t.people.where((p) => !p.child)) {
      p.hurt = 5;
    }
    expect(leavers(t), isEmpty, reason: 'no grown one free');
  });

  test('a grown crowded tribe splits', () {
    final w = _crowded();
    final mother = w.people.tribe!;
    final camp = mother.camp;
    final size = w.land.size;
    expect(
      crowded(
        mother,
        w.people.mapOf(w),
        w.people.foodOf(w)!,
        (i) => w.people.fog!.isSeen(i),
      ),
      isTrue,
    );
    final told = _endYear(w);
    expect(w.people.tribes, hasLength(2));
    final branch = w.people.tribes.last;
    expect(identical(w.people.tribe, mother), isTrue);
    expect(branch.people, hasLength(10));
    for (final grown in [true, false]) {
      expect(
        branch.people.where((p) => p.female == grown && !p.child).length,
        inInclusiveRange(3, 4),
      );
    }
    expect(branch.people.where((p) => p.child).length, inInclusiveRange(3, 4));
    expect(mother.people, hasLength(20));
    expect(
      jsonEncode(branch.knowledge.toJson()),
      jsonEncode(mother.knowledge.toJson()),
    );
    expect(branch.onRoute, isTrue);
    expect(
      _apart(branch.route.last, camp, size),
      greaterThanOrEqualTo(People.farMove),
    );
    expect(branch.name, isNot(mother.name));
    expect(branch.id, w.people.nextTribe - 1);
    expect(branch.lastSplit, mother.lastSplit);
    expect(branch.arrivedYear, w.year);
    expect(branch.lastCamps, isEmpty);
    expect(w.people.lives.splits, 1);
    final lines = [
      for (final e in told)
        if (e.event == ChronicleEvent.tribeSplit) e,
    ];
    expect(lines, hasLength(1));
    expect(lines.single.args, {
      'tribe': mother.name,
      'count': '10',
      'newTribe': branch.name,
    });
    // Each going carries food for the first leg.
    expect(branch.people.every((p) => p.task == Task.move), isTrue);
    expect(branch.people.every((p) => p.pack > 0), isTrue);
  });

  test('a split counts the eggs of spring however the food was left', () {
    // The year ends on the first tick of spring, and the eggs are laid
    // anew with it. Round the camp is so much food that the tribe is
    // crowded without the eggs, and not with them: People.splitFrom at the
    // richest camp.
    final w = _grownCopy();
    final t = w.people.tribe!..camp = _richest(w);
    _people(w, women: 10, men: 10, children: People.splitFrom - 20);
    final need = t.people.length * Nature.secondsPerYear * People.crowdYears;
    final laid = _eggsLaid(w);
    expect(laid, greaterThan(0));
    _cutFood(w, (need + laid / 2) / (need / People.crowdYears));
    // A world stepped last in winter holds that it is not spring; one read
    // back holds that it is, till its first step.
    final winter = _copy(w), read = _copy(w);
    winter.people.foodOf(winter)!.spring = false;
    read.people.foodOf(read);
    _endYear(winter);
    _endYear(read);
    expect(read.people.tribes, hasLength(1));
    expect(
      jsonEncode(winter.people.toJson()),
      jsonEncode(read.people.toJson()),
    );
  });

  test('the branch starts with no hides, no cold and no time at a camp', () {
    final w = _crowded();
    final mother = w.people.tribe!
      ..hides = 7
      ..chill = 300
      ..knowledge.add(Known(Knowing.shelter, year: w.year!));
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.hides, 0);
    expect(branch.chill, 0);
    expect(branch.atCamp, 0);
    expect(branch.knowsShelter, isTrue);
    expect(mother.hides, 7);
  });

  test('the branch knows fire with no need, wildfire nor bones of its own', () {
    final w = _crowded();
    final mother = w.people.tribe!
      ..fireTime = 200
      ..fireYear = w.year! - 1
      ..taken = 9
      ..knowledge.add(Known(Knowing.fire, year: w.year!));
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.fireTime, 0);
    expect(branch.fireYear, isNull);
    expect(branch.taken, 0);
    expect(branch.knowsFire, isTrue);
    expect(mother.taken, 9);
  });

  test('the branch knows wells with no need of its own', () {
    final w = _crowded();
    final mother = w.people.tribe!
      ..wellTime = 60
      ..knowledge.add(Known(Knowing.well, year: w.year!));
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.wellTime, 0);
    expect(branch.knowsWell, isTrue);
    expect(mother.wellTime, 60);
  });

  test('the branch ties rafts with no need of its own', () {
    final w = _crowded();
    // Short of the next raft ([People.raftAgain]): the need stays.
    const need = People.raftAgain / 2;
    final mother = w.people.tribe!
      ..raftTime = need
      ..knowledge.add(Known(Knowing.raft, year: w.year!));
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.raftTime, 0);
    expect(branch.knowsRaft, isTrue);
    expect(mother.raftTime, need);
  });

  test('the branch ties no raft of its own and no need of it', () {
    final w = _crowded();
    final mother = w.people.tribe!
      ..raftTime = 60
      ..raftAt = 5
      ..knowledge.add(Known(Knowing.raft, year: w.year!));
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.raftAt, isNull);
    expect(branch.raftTime, 0);
    expect(branch.knowsRaft, isTrue);
  });

  test('the branch quarries with no need of its own', () {
    final w = _crowded();
    final mother = w.people.tribe!
      ..quarryTime = 60
      ..knowledge.add(Known(Knowing.quarry, year: w.year!));
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.quarryTime, 0);
    expect(branch.knowsQuarry, isTrue);
    expect(mother.quarryTime, 60);
  });

  test('the branch remembers the ores the mother found', () {
    final w = _crowded();
    w.people.tribe!.knowledge.add(
      Known(Knowing.ore, ore: Ore.copper, year: w.year!),
    );
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, w.people.tribe), isFalse);
    expect(branch.knowledge.knows(Knowing.ore, ore: Ore.copper), isTrue);
  });

  test('the branch carries off no stone and no houses of stone', () {
    final w = _crowded();
    final mother = w.people.tribe!
      ..stones = 5
      ..stoneHouses = 2;
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.stones, 0);
    expect(branch.stoneHouses, 0);
    expect(mother.stones, 5);
    expect(mother.stoneHouses, 2);
  });

  test('the branch digs no pit; the mother digs on', () {
    final w = _crowded();
    final mother = w.people.tribe!;
    mother.digAt = mother.camp;
    w.people.wells.add(Well(cell: mother.camp, tribe: mother.id));
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(identical(branch, mother), isFalse);
    expect(branch.digAt, isNull);
    expect(mother.digAt, mother.camp);
  });

  test('the dwellings stay with those who stay', () {
    final w = _crowded();
    final mother = w.people.tribe!;
    final d = Dwelling(
      cell: mother.camp,
      tribe: mother.id,
      frame: Frame.poles,
      done: 1,
      builtYear: w.year!,
    );
    w.people.dwellings.add(d);
    _endYear(w);
    expect(w.people.tribes, hasLength(2));
    expect(w.people.dwellings, [same(d)]);
    expect(d.tribe, mother.id);
    expect(w.people.housed(w.people.tribes.last), 0);
  });

  test('knowledge on its way to the mother is on its way to the branch', () {
    final w = _crowded();
    final mother = w.people.tribe!;
    final k = Known(Knowing.stone, year: w.year!);
    w.people.sent.send(mother.id, w.year! + 6, k);
    w.people.sent.send(mother.id + 50, w.year! + 4, k);
    _endYear(w);
    final branch = w.people.tribes.last;
    expect(w.people.sent.toJson(), [
      {'to': mother.id, 'year': w.year! + 5, 'known': k.toJson()},
      {'to': branch.id, 'year': w.year! + 5, 'known': k.toJson()},
      {'to': mother.id + 50, 'year': w.year! + 3, 'known': k.toJson()},
    ]);
  });

  group('who is out stays', () {
    // With all free, the share takes the second youngest of each sort:
    // so would it the one made not free here, were they free.
    List<Person> byAge(Tribe t, bool Function(Person p) of) =>
        t.people.where(of).toList()..sort((a, b) => a.age.compareTo(b.age));
    Person woman(Tribe t) => byAge(t, (p) => p.female && !p.child)[1];
    Person man(Tribe t) => byAge(t, (p) => !p.female && !p.child)[1];
    Person child(Tribe t) => byAge(t, (p) => p.child)[1];
    test('all free, the second youngest of each go', () {
      final t = _crowded().people.tribe!;
      expect(leavers(t), containsAll([woman(t), man(t), child(t)]));
    });
    final cases = <String, Person Function(Tribe t)>{
      'a hunter out hunting': (t) => man(t)
        ..task = Task.hunt
        ..prey = 7,
      'a scout out scouting': (t) => man(t)..task = Task.scout,
      'one hurt': (t) => woman(t)..hurt = 10,
      'one sick': (t) => child(t)..sick = 10,
    };
    for (final MapEntry(key: name, value: out) in cases.entries) {
      test(name, () {
        final w = _crowded();
        final t = w.people.tribe!;
        final p = out(t);
        expect(leavers(t), isNot(contains(p)));
        _endYear(w);
        expect(w.people.tribes, hasLength(2));
        expect(w.people.tribes.last.people, isNot(contains(p)));
        expect(t.people, contains(p));
      });
    }
    // One who died this step, buried only as it ends, stays to be buried.
    test('one dead', () {
      final t = _crowded().people.tribe!;
      final p = woman(t);
      expect(leavers(t, dead: (q) => q == p), isNot(contains(p)));
      expect(leavers(t, dead: (q) => q == p), hasLength(10));
    });
    // A tribe any of which runs does not split at all: the share alone.
    test('one running', () {
      final t = _crowded().people.tribe!;
      final p = woman(t)..fleeing = true;
      expect(leavers(t), isNot(contains(p)));
    });
  });

  test('the place lies apart from the camps the mother left', () {
    // Where the branch goes from a mother that left no camp, the mother
    // left a camp at: the branch goes elsewhere, apart from it.
    final first = _crowded();
    _endYear(first);
    final was = first.people.tribes.last.route.last;
    final w = _crowded();
    final mother = w.people.tribe!..lastCamps.add(was);
    _endYear(w);
    expect(w.people.tribes, hasLength(2));
    final to = w.people.tribes.last.route.last;
    expect(to, isNot(was));
    for (final c in [mother.camp, ...mother.lastCamps]) {
      expect(_apart(to, c, w.land.size), greaterThanOrEqualTo(People.farMove));
    }
  });

  group('no split when', () {
    // Each case's world, crowded but for one thing; split as they are
    // and with no splits at all, they go the same.
    final cases = <String, World Function()>{
      'one fewer than splitFrom': () => _with(
        _crowded(),
        (w) => _people(w, women: 10, men: 10, children: People.splitFrom - 21),
      ),
      // Food for more than crowdYears years is not crowded.
      'food past crowdYears': () => _with(_grownCopy(), (w) {
        w.people.tribe!.camp = _richest(w);
        _people(w, women: 10, men: 10, children: People.splitFrom - 20);
        _cutFood(w, People.crowdYears + 0.25);
      }),
      'on route': () => _with(
        _crowded(),
        (w) => w.people.tribe!.route.add(w.people.tribe!.camp + 1),
      ),
      'one runs': () =>
          _with(_crowded(), (w) => w.people.tribe!.people[25].fleeing = true),
      '10 years after a split': () =>
          _with(_crowded(), (w) => w.people.tribe!.lastSplit = w.year! - 10),
      'tribesMost tribes': () => _with(_crowded(), _tribesMost),
      'no place past farMove': () =>
          _with(_crowded(), (w) => _unseenFar(w, People.farMove)),
      'splits: false': () => _noSplits(_crowded()),
    };
    for (final MapEntry(key: name, value: make) in cases.entries) {
      test(name, () {
        final made = make();
        final tribes = made.people.tribes.length;
        final w = name == 'splits: false' ? made : _copy(made);
        final none = _noSplits(made);
        _endYear(w);
        _endYear(none);
        expect(w.people.tribes, hasLength(tribes));
        expect(w.people.lives.splits, 0);
        expect(jsonEncode(w.people.toJson()), jsonEncode(none.people.toJson()));
      });
    }
  });

  group('the land feeds', () {
    // The camp's land cut to an island of so many cells that it feeds a
    // tribe for each People.landPerTribe of them, and one at least.
    const fed = People.landPerTribe;

    /// [made] and a copy of it never dividing, each cut to an island of
    /// [cells] ([_island]), their years ended; the first is checked not
    /// to have split, and to be the same as the second.
    void noSplit(World made, int cells) {
      final tribes = made.people.tribes.length;
      final w = _copy(made), none = _noSplits(made);
      _island(w, cells);
      _island(none, cells);
      _endYear(w);
      _endYear(none);
      final m = w.people.mapOf(w);
      expect(m.pieces.cells[m.pieces.id[w.people.tribe!.camp]], cells);
      expect(w.people.tribes, hasLength(tribes));
      expect(w.people.lives.splits, 0);
      expect(jsonEncode(w.people.toJson()), jsonEncode(none.people.toJson()));
    }

    /// The branch of [w], split this year, goes to the piece of land of
    /// its mother's camp, of [cells] cells.
    void splitOn(World w, int cells) {
      expect(w.people.lives.splits, 1);
      final m = w.people.mapOf(w), piece = m.pieces.id[w.people.tribe!.camp];
      expect(m.pieces.cells[piece], cells);
      final branch = w.people.tribes.last;
      expect(branch.onRoute, isTrue);
      expect(m.pieces.id[branch.route.last], piece);
    }

    test('no split on an island that feeds one tribe', () {
      noSplit(_crowded(), 2 * fed - 1);
    });

    test('a split on an island that feeds two', () {
      final w = _crowded();
      _island(w, 2 * fed);
      _endYear(w);
      expect(w.people.tribes, hasLength(2));
      splitOn(w, 2 * fed);
    });

    test('no split on an island with as many tribes as it feeds', () {
      // A tribe more on the island, at the mother's camp: two of two.
      noSplit(
        _with(_crowded(), (w) => _tribeAt(w, w.people.tribe!.camp)),
        2 * fed,
      );
      // The same tribe on other land counts not.
      final w = _crowded();
      final far = _reached(w).last;
      _tribeAt(w, far);
      _island(w, 2 * fed);
      _endYear(w);
      final m = w.people.mapOf(w);
      expect(m.walk[far], isTrue);
      expect(m.pieces.id[far], isNot(m.pieces.id[w.people.tribe!.camp]));
      expect(w.people.tribes, hasLength(3));
      splitOn(w, 2 * fed);
    });
  });

  group('an island across a raft', () {
    // Two islands of [small] cells each, the camp on the first and a ready
    // raft between them ([_archipelago]): the piece is the two, and it
    // feeds one tribe by its cells.
    const small = People.moveLandPerTribe * 9 ~/ 10;

    /// The island of [w]'s branch, if it split.
    int branchIsle(World w) {
      final m = w.people.mapOf(w);
      return m.isles.id[_goal(w.people.tribes.last)];
    }

    test('the branch of a crowded tribe goes to the empty island', () {
      final w = _crowded();
      _archipelago(w, small);
      final camp = w.people.tribe!.camp;
      _endYear(w);
      final k = w.people.mapOf(w);
      expect(k.pieces.cells, hasLength(1));
      expect(k.isles.cells, hasLength(2));
      expect(k.pieces.cells.single, lessThan(2 * People.moveLandPerTribe));
      expect(w.people.tribes, hasLength(2));
      expect(w.people.lives.splits, 1);
      expect(branchIsle(w), isNot(k.isles.id[camp]));
      expect(branchIsle(w), greaterThanOrEqualTo(0));
    });

    test('no split where a tribe lives on the other island', () {
      final w = _crowded();
      final far = _archipelago(w, small);
      _tribeAt(w, far);
      _endYear(w);
      expect(w.people.tribes, hasLength(2));
      expect(w.people.lives.splits, 0);
    });

    test('no split where a tribe goes to the other island', () {
      final w = _crowded();
      final far = _archipelago(w, small);
      _tribeAt(w, w.people.tribe!.camp);
      w.people.tribes.last.route.add(far);
      _endYear(w);
      expect(w.people.lives.splits, 0);
    });

    test('a big tribe parts as it leaves, to the empty island', () {
      final w = _leaving();
      _archipelago(w, small);
      final camp = w.people.tribe!.camp;
      _step(w);
      final m = w.people.mapOf(w);
      expect(w.people.lives.splits, 1);
      expect(branchIsle(w), isNot(m.isles.id[camp]));
      expect(branchIsle(w), greaterThanOrEqualTo(0));
      // Not to the island the mother goes to, that is taken.
      expect(branchIsle(w), isNot(m.isles.id[_goal(w.people.tribe!)]));
    });

    test('a big tribe going to the other island leaves whole', () {
      // The camp's island is too small to move on it, the other holds
      // much: the tribe goes across, and the island it goes to is not one
      // left empty, so it parts from no one.
      final w = _leaving();
      _archipelago(w, 9, other: 2 * People.moveLandPerTribe - 400);
      final camp = w.people.tribe!.camp;
      _step(w);
      final m = w.people.mapOf(w), mother = w.people.tribe!;
      expect(m.isles.id[mother.camp], isNot(m.isles.id[camp]));
      expect(w.people.lives.splits, 0);
      expect(w.people.tribes, hasLength(1));
    });

    test('a big tribe leaves whole where the other island is taken', () {
      final w = _leaving();
      final far = _archipelago(w, small);
      _tribeAt(w, far);
      _step(w);
      expect(w.people.lives.splits, 0);
    });

    test('where the cells feed another it goes where it did', () {
      // Two islands of a tribe's land each: the piece feeds two by cells.
      final w = _crowded();
      _archipelago(w, People.landPerTribe);
      final tribes = w.people.tribes.length;
      _endYear(w);
      expect(w.people.tribes, hasLength(tribes + 1));
      expect(w.people.lives.splits, 1);
      // Not told where to go: the branch camps where the old rule puts it,
      // on the mother's own island, which the islands rule would forbid.
      final m = w.people.mapOf(w);
      expect(m.pieces.cells, hasLength(1));
      expect(m.isles.cells, hasLength(2));
      expect(
        m.isles.id[_goal(w.people.tribes.last)],
        m.isles.id[w.people.tribe!.camp],
      );
    });

    test('one of the branch on the raft as the tribe parts rides over, '
        'one of the branch, and the world reads back the same', () {
      final w = _crowded();
      _archipelago(w, small);
      final t = w.people.tribe!, c = w.people.crossings.single;
      final size = w.land.size;
      final p = leavers(t).first;
      // The year ends at the last tick of the step: they get on just before.
      for (var k = 0; k < Nature.ticksPerStep - 1; k++) {
        w.step();
      }
      p
        ..tx = c.far % size + 0.5
        ..ty = c.far ~/ size + 0.5
        ..task = Task.move;
      c
        ..at = 0.5
        ..heading = 1
        ..riders.add(p.id);
      final year = w.year;
      w.step();
      expect(w.year, isNot(year), reason: 'the year ended');
      expect(w.people.lives.splits, 1);
      final branch = w.people.tribes.last;
      expect(branch.people, contains(p));
      expect(t.people, isNot(contains(p)));
      expect(c.riders, [p.id], reason: 'still on the raft');
      final back = _copy(w);
      var off = false;
      for (var k = 0; k < Nature.ticksPerStep; k++) {
        w.step();
        back.step();
        if (!c.riders.contains(p.id)) off = true;
      }
      expect(off, isTrue, reason: 'stepped off');
      final ids = [
        for (final q in w.people.tribes) ...q.people.map((q) => q.id),
      ];
      expect(ids.toSet(), hasLength(ids.length), reason: 'no one twice');
      expect(ids, contains(p.id));
      expect(branch.people, contains(p));
      final m = w.people.mapOf(w);
      expect(m.afloat[p.y.floor() * size + p.x.floor()], isFalse);
      expect(jsonEncode(back.people.toJson()), jsonEncode(w.people.toJson()));
    });

    test('is read back the same once split', () {
      final w = _crowded();
      _archipelago(w, small);
      _endYear(w);
      expect(w.people.lives.splits, 1);
      final c = _copy(w);
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        _step(w);
        _step(c);
      }
      expect(jsonEncode(c.people.toJson()), jsonEncode(w.people.toJson()));
    });
  });

  test('a world with no raft runs the same with the islands rule off', () {
    // Broadleaf splits much and ties no raft in 100 years: the rule of the
    // islands never fires, and the world is the same without it.
    final w = _arrived(Preset.broadleaf, 1);
    final off = _copy(w);
    off.people.islesFeed = false;
    on(World x) {
      for (var k = 0; k < 100 * Nature.stepsPerYear; k++) {
        _step(x);
      }
    }

    on(w);
    on(off);
    expect(w.people.crossings.where((c) => c.ready), isEmpty);
    expect(w.people.lives.splits, greaterThan(0));
    expect(jsonEncode(w.people.toJson()), jsonEncode(off.people.toJson()));
  });

  test('two islands with no raft between them split as they did', () {
    final w = _crowded();
    _archipelago(w, People.moveLandPerTribe * 9 ~/ 10, raft: false);
    final tribes = w.people.tribes.length;
    _endYear(w);
    final m = w.people.mapOf(w);
    expect(m.pieces.cells, hasLength(2));
    expect(m.isles.id, m.pieces.id);
    expect(w.people.tribes, hasLength(tribes));
    expect(w.people.lives.splits, 0);
  });

  test('a split mid-way is read back the same', () {
    final w = _crowded();
    _endYear(w);
    final branch = w.people.tribes.last;
    final stages = [branch.camp, ...branch.route];
    expect(stages.length, greaterThanOrEqualTo(2));
    var k = 0;
    while (branch.camp != stages[1]) {
      _step(w);
      expect(++k, lessThan(2 * Nature.stepsPerYear), reason: 'never went on');
    }
    final c = _copy(w);
    for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
      _step(w);
      _step(c);
      if (k % 20 == 0 || k == 2 * Nature.stepsPerYear - 1) {
        expect(
          jsonEncode(c.people.toJson()),
          jsonEncode(w.people.toJson()),
          reason: 'step $k',
        );
      }
    }
    expect(c.tick, w.tick);
  });

  test('the mother does not move for the leavers', () {
    final w = _crowded();
    final mother = w.people.tribe!;
    final camp = mother.camp;
    _endYear(w);
    expect(w.people.tribes, hasLength(2));
    expect(mother.camp, camp);
    expect(mother.moving, isFalse);
    expect(mother.onRoute, isFalse);
    final branch = w.people.tribes.last;
    for (var k = 0; k < Nature.stepsPerYear ~/ 2; k++) {
      _step(w);
      expect(mother.camp, camp, reason: 'step $k');
    }
    expect(branch.camp, isNot(camp));
  });

  test('lines name the tribe once there are two', () {
    // The mother's camp turns to a lake: the camp moves on at once.
    Iterable<ChronicleEntry> moved(World w) {
      final t = w.people.tribe!;
      w.nature.volcano.landChanged(w.land.changed(water: {t.camp: Water.lake}));
      final before = w.chronicle.entries.length;
      _step(w);
      return w.chronicle.entries
          .skip(before)
          .where((e) => e.event == ChronicleEvent.tribeMoved);
    }

    final alone = _grownCopy();
    final p = alone.people.tribe!.people.first;
    final lone = alone.people.poison(alone, p, Food.berries, 0, dies: false);
    expect(lone.single.args, isNot(contains('tribe')));
    final lonely = moved(alone);
    expect(lonely, hasLength(1));
    expect(lonely.single.args, isEmpty);

    final w = _crowded();
    _endYear(w);
    expect(w.people.tribes, hasLength(2));
    final mother = w.people.tribe!, branch = w.people.tribes.last;
    final poisoned = w.people.poison(
      w,
      mother.people.first,
      Food.berries,
      0,
      dies: false,
    );
    expect(poisoned.single.args['tribe'], mother.name);
    final went = moved(w);
    expect(went, hasLength(1));
    expect(went.single.args, {'tribe': mother.name});

    branch.people.clear();
    final before = w.chronicle.entries.length;
    _step(w);
    final died = w.chronicle.entries
        .skip(before)
        .where((e) => e.event == ChronicleEvent.tribeDied);
    expect(died, hasLength(1));
    expect(died.single.args['tribe'], branch.name);
    expect(w.people.tribes, hasLength(1));
  });

  group('a big tribe leaving its camp', () {
    test('parts with a third, who go a way of their own', () {
      final w = _leaving();
      final mother = w.people.tribe!;
      final camp = mother.camp, size = w.land.size;
      final before = w.chronicle.entries.length;
      _step(w);
      expect(w.people.tribes, hasLength(2));
      expect(identical(w.people.tribe, mother), isTrue);
      final branch = w.people.tribes.last;
      expect(branch.people, hasLength(15));
      expect(mother.people, hasLength(People.moveSplitFrom - 15));
      expect(mother.moving, isTrue);
      expect(branch.moving, isTrue);
      final to = _goal(mother), went = _goal(branch);
      expect(_apart(to, camp, size), greaterThan(0));
      expect(_apart(went, to, size), greaterThanOrEqualTo(People.farMove));
      expect(_apart(went, camp, size), greaterThanOrEqualTo(People.farMove));
      expect(w.people.lives.splits, 1);
      expect(branch.lastSplit, mother.lastSplit);
      expect(branch.arrivedYear, mother.lastSplit);
      // Each going carries food for the first leg.
      expect(branch.people.every((p) => p.task == Task.move), isTrue);
      expect(branch.people.every((p) => p.pack > 0), isTrue);
      final lines = [
        for (final e in w.chronicle.entries.skip(before))
          if (e.event == ChronicleEvent.tribeSplit) e,
      ];
      expect(lines, hasLength(1));
      expect(lines.single.args, {
        'tribe': mother.name,
        'count': '15',
        'newTribe': branch.name,
      });
    });

    test('splits where its land feeds another only as it leaves', () {
      // An island of fewer cells than two tribes need as a year ends,
      // and as many as two need as one leaves.
      const cells = 2 * People.landPerTribe - 1;
      expect(cells, greaterThanOrEqualTo(2 * People.moveLandPerTribe));
      final w = _leaving(island: cells);
      _step(w);
      expect(w.people.lives.splits, 1);
      final m = w.people.mapOf(w);
      final piece = m.pieces.id[_goal(w.people.tribe!)];
      expect(m.pieces.cells[piece], lessThan(2 * People.landPerTribe));
      expect(m.pieces.id[_goal(w.people.tribes.last)], piece);
    });

    test('leaves whole where its land feeds one as it leaves', () {
      // The land waits in the world to be taken; a copy read from JSON
      // would not take it.
      const cells = 2 * People.moveLandPerTribe - 1;
      final w = _leaving(island: cells);
      _step(w);
      expect(w.people.tribe!.moving, isTrue);
      expect(w.people.tribes, hasLength(1));
      expect(w.people.lives.splits, 0);
      final m = w.people.mapOf(w);
      expect(m.pieces.cells[m.pieces.id[_goal(w.people.tribe!)]], cells);
    });

    test('is read back the same once split', () {
      final w = _leaving();
      _step(w);
      expect(w.people.lives.splits, 1);
      final c = _copy(w);
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        _step(w);
        _step(c);
      }
      expect(jsonEncode(c.people.toJson()), jsonEncode(w.people.toJson()));
    });

    group('leaves whole', () {
      // Each case's world leaving its camp but for one thing; left as
      // they are and with no splits at all, they go the same.
      final cases = <String, World Function()>{
        'one fewer than moveSplitFrom': () =>
            _leaving(people: People.moveSplitFrom - 1),
        'tribesMost tribes': () => _with(_leaving(), _tribesMost),
        'splits: false': () => _noSplits(_leaving()),
      };
      for (final MapEntry(key: name, value: make) in cases.entries) {
        test(name, () {
          final made = make();
          final tribes = made.people.tribes.length;
          final w = name == 'splits: false' ? made : _copy(made);
          final none = _noSplits(made);
          _step(w);
          _step(none);
          expect(w.people.tribe!.moving, isTrue);
          expect(w.people.tribes, hasLength(tribes));
          expect(w.people.lives.splits, 0);
          expect(
            jsonEncode(w.people.toJson()),
            jsonEncode(none.people.toJson()),
          );
        });
      }
    });
  });
}

/// [_grown] read back, its tribe made [people], a third grown women, a
/// third grown men, the rest children, split this year, so that it does
/// not split as the year ends; the food round its camp cut to half a year
/// of theirs ([_cutFood]), and the next step it leaves for food. With
/// [island], the land round the camp is cut to an island of so many cells
/// ([_island]).
World _leaving({int people = People.moveSplitFrom, int? island}) {
  final w = _grownCopy();
  final third = people ~/ 3;
  _people(w, women: third, men: third, children: people - 2 * third);
  w.people.tribe!
    ..lastSplit = w.year!
    ..moveRest = 0;
  if (island != null) _island(w, island);
  _cutFood(w, 0.5);
  return w;
}

/// Where [t] goes: the last stage of its way, or its camp.
int _goal(Tribe t) => t.route.isEmpty ? t.camp : t.route.last;

/// [w] given tribes up to [People.tribesMost], each six of its first
/// tribe's people at its camp.
void _tribesMost(World w) {
  final first = w.people.tribe!;
  for (var k = 1; k < People.tribesMost; k++) {
    w.people.tribes.add(
      Tribe(
        id: w.people.nextTribe++,
        people: [
          for (final p in first.people.take(6))
            Person.fromJson({...p.toJson(), 'id': w.people.nextId++}),
        ],
        camp: first.camp,
        arrivedYear: w.year!,
        arrivedCount: 6,
      ),
    );
  }
}

/// The cells people walk on that a way leads to from the camp of [w]'s
/// tribe, the nearest by its ways ([PeopleMap.waysTo]) first, the first
/// of equals.
List<int> _reached(World w) {
  final t = w.people.tribe!, m = w.people.mapOf(w);
  final ways = m.waysTo(t.camp);
  return [
    for (var i = 0; i < m.walk.length; i++)
      if (m.walk[i] && ways[i] < NatureMap.unreached) i,
  ]..sort((a, b) {
    final by = ways[a].compareTo(ways[b]);
    return by != 0 ? by : a.compareTo(b);
  });
}

/// The [cells] cells of [_reached] nearest the camp of [w]'s tribe:
/// together they are one piece of land, and land is left beyond them.
List<int> _nearest(World w, int cells) {
  final near = _reached(w);
  expect(near.length, greaterThan(cells), reason: 'land to cut');
  return near.take(cells).toList();
}

/// The land of [w] cut, round the camp of its tribe, to an island of the
/// [cells] cells people walk on nearest it ([_nearest]): the land beside
/// it becomes a lake. The next step takes the land, before its year ends.
void _island(World w, int cells) {
  final island = _nearest(w, cells).toSet();
  final size = w.land.size, walk = w.people.mapOf(w).walk;
  final lake = <int, Water>{};
  for (final i in island) {
    final x = i % size;
    for (final j in [
      if (x > 0) i - 1,
      if (x < size - 1) i + 1,
      if (i >= size) i - size,
      if (i < size * (size - 1)) i + size,
    ]) {
      if (walk[j] && !island.contains(j)) lake[j] = Water.lake;
    }
  }
  w.nature.volcano.landChanged(w.land.changed(water: lake));
}

/// The land of [w] cut to two islands of [cells] cells each, the first
/// round the camp of its tribe ([_nearest]) and the second across a cell of
/// water on one axis from it ([other] cells if told), everything else a
/// lake; with [raft] a ready crossing joins them. The first cell of the
/// second island.
int _archipelago(World w, int cells, {bool raft = true, int? other}) {
  final size = w.land.size, m = w.people.mapOf(w), walk = m.walk;
  final first = _nearest(w, cells).toSet();
  List<int> around(int i) => [
    if (i % size > 0) i - 1,
    if (i % size < size - 1) i + 1,
    if (i >= size) i - size,
    if (i < size * (size - 1)) i + size,
  ];
  int? near, far;
  for (final i in first.toList()..sort()) {
    for (final d in [1, -1, size, -size]) {
      final over = i + 2 * d, mid = i + d;
      if (over < 0 || over >= size * size) continue;
      // One axis, no wrap along a row.
      if (d.abs() == 1 && over ~/ size != i ~/ size) continue;
      if (!walk[mid] || first.contains(mid)) continue;
      if (!walk[over] || first.contains(over)) continue;
      if (around(over).any(first.contains)) continue;
      near = i;
      far = over;
      break;
    }
    if (near != null) break;
  }
  expect(near, isNotNull, reason: 'a place for the raft');
  final second = <int>{far!};
  final queue = [far];
  for (var h = 0; h < queue.length && second.length < (other ?? cells); h++) {
    for (final j in around(queue[h])) {
      if (second.length >= (other ?? cells)) break;
      if (!walk[j] || first.contains(j) || second.contains(j)) continue;
      if (around(j).any(first.contains)) continue;
      second.add(j);
      queue.add(j);
    }
  }
  expect(second.length, other ?? cells, reason: 'land for the second island');
  final lake = <int, Water>{
    for (var i = 0; i < walk.length; i++)
      if (walk[i] && !first.contains(i) && !second.contains(i)) i: Water.lake,
  };
  w.nature.volcano.landChanged(w.land.changed(water: lake));
  if (raft) {
    w.people.crossings.add(
      Ferry(
        near: near!,
        far: far,
        tribe: w.people.tribe!.id,
        ready: true,
        year: w.year,
      ),
    );
    w.people.crossingsChanged();
  }
  return far;
}

/// [w] given a tribe of six of its first tribe's people, at [camp] and
/// standing there.
void _tribeAt(World w, int camp) {
  final size = w.land.size;
  w.people.tribes.add(
    Tribe(
      id: w.people.nextTribe++,
      people: [
        for (final p in w.people.tribe!.people.take(6))
          Person.fromJson({
            ...p.toJson(),
            'id': w.people.nextId++,
            for (final k in ['x', 'px', 'tx']) k: camp % size + 0.5,
            for (final k in ['y', 'py', 'ty']) k: camp ~/ size + 0.5,
            'task': Task.rest.name,
          }),
      ],
      camp: camp,
      arrivedYear: w.year!,
      arrivedCount: 6,
    ),
  );
}

/// [w] once [f] made it.
World _with(World w, void Function(World w) f) {
  f(w);
  return w;
}

/// [w]'s tribe given stone, on two islands of [cells] cells each with no
/// raft between them: the camp's island feeds no other tribe and the far one
/// is empty. Wood lies on all the land, or on none. The first cell of the
/// far island.
int _isled(World w, {bool stone = true, int cells = 25, bool wood = true}) {
  final walk = w.people.mapOf(w).walk, f = w.nature.forest;
  for (var i = 0; i < walk.length; i++) {
    if (!walk[i]) continue;
    f.dead[i] = wood ? 5 : 0;
    if (!wood) f.tree[i] = null;
  }
  final far = _archipelago(w, cells, raft: false);
  if (stone) {
    w.people.tribe!.knowledge.add(Known(Knowing.stone, year: w.year!));
  }
  return far;
}

/// [w] stepped to the end of its year with its tribe not to split, so the
/// land [_isled] cut is taken and nothing else has happened.
void _taken(World w) {
  w.people.tribe!.lastSplit = w.year!;
  _endYear(w);
}

/// The island of [cell] on [w]'s map.
int _isleOf(World w, int cell) => w.people.mapOf(w).isles.id[cell];

/// [w] given, past the two islands of [_isled], a third of one cell: a
/// lake cell two cells off a cell of the camp's island with no land by it,
/// made land and seen; with [near], one by a cell within two of it.
void _thirdIsle(World w, {int? near}) {
  final m = w.people.mapOf(w), size = w.land.size;
  final own = m.isles.id[w.people.tribe!.camp];
  for (var i = 0; i < size * size; i++) {
    if (m.isles.id[i] != own) continue;
    if (near != null && _apart(i, near, size) > 2) continue;
    for (final d in [1, -1, size, -size]) {
      final over = i + 2 * d;
      if (over < 0 || over >= size * size) continue;
      if (d.abs() == 1 && over ~/ size != i ~/ size) continue;
      if (w.land.water[i + d] != Water.lake) continue;
      if (w.land.water[over] != Water.lake) continue;
      final next = [
        if (over % size > 0) over - 1,
        if (over % size < size - 1) over + 1,
        if (over >= size) over - size,
        if (over < size * (size - 1)) over + size,
      ];
      if (next.any((j) => m.walk[j])) continue;
      w.nature.volcano.landChanged(w.land.changed(water: {over: Water.none}));
      w.people.fog!.seen[over] = 1;
      w.nature.forest.dead[over] = 5;
      _step(w);
      return;
    }
  }
  fail('a place for a third island');
}

/// [w]'s tribe holding a raft it ties from the site [People.raftSite]
/// finds, as the end of a year gives it.
Ferry _tied(World w) {
  final t = w.people.tribe!, site = w.people.raftSite(w, t)!;
  t.raftAt = site.near;
  final c = Ferry(near: site.near, far: site.far, tribe: t.id);
  w.people.crossings.add(c);
  w.people.crossingsChanged();
  return c;
}

/// [w]'s tribe moved, whole, to the near landing of the first shore of its
/// piece, once the land of [_isled] is taken ([_taken]); with [richest],
/// to the one with the most food round it.
void _campAtShore(World w, {bool richest = false, int? at}) {
  final t = w.people.tribe!, m = w.people.mapOf(w), size = w.land.size;
  final shores = m.shores.where(
    (s) => m.pieces.id[s.near] == m.pieces.id[t.camp],
  );
  var near = at ?? shores.first.near;
  if (richest && at == null) {
    // The landing with the most food round it, the first of equals.
    var most = -1.0;
    for (final s in shores) {
      final here = _foodAt(w, t, s.near);
      if (here > most) {
        most = here;
        near = s.near;
      }
    }
  }
  t.camp = near;
  for (final p in t.people) {
    p
      ..x = near % size + 0.5
      ..y = near ~/ size + 0.5
      ..px = p.x
      ..py = p.y
      ..tx = p.x
      ..ty = p.y;
  }
}

/// Whether [t] left its camp [camp] in the step just run.
bool _left(Tribe t, int camp) => t.moving || t.onRoute || t.camp != camp;

void _rafts() {
  group('a crowded tribe ties a raft', () {
    test('a tribe that knows stone takes up a site to the empty island', () {
      final w = _crowded(), t = w.people.tribe!;
      final far = _isled(w);
      expect(t.knowsRaft, isFalse);
      _endYear(w);
      expect(t.raftAt, isNotNull);
      final c = w.people.crossingAt(t.raftAt!)!;
      expect(c.ready, isFalse);
      expect(c.tribe, t.id);
      expect(_isleOf(w, c.far), _isleOf(w, far));
      expect(w.people.tribes, hasLength(1));
      expect(w.people.lives.splits, 0);
      expect(t.raftTime, 0);
    });

    test('a tribe that knows rafts too', () {
      final w = _crowded(), t = w.people.tribe!;
      _isled(w);
      t.knowledge.add(Known(Knowing.raft, year: w.year!));
      _endYear(w);
      expect(t.raftAt, isNotNull);
    });

    test('without stone it does not', () {
      final w = _crowded(), t = w.people.tribe!;
      _isled(w, stone: false);
      expect(t.knowsStone, isFalse);
      _endYear(w);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, isEmpty);
    });

    test('a tribe below splitFrom does not', () {
      // One fewer than splitFrom: the island's food would be too little
      // for any number.
      final w = _with(
        _crowded(),
        (w) => _people(w, women: 10, men: 10, children: People.splitFrom - 21),
      );
      final t = w.people.tribe!;
      _isled(w);
      _endYear(w);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, isEmpty);
    });

    /// A tribe of [people] on a big island at the shore, with a site, wood
    /// and a year gone since the land was cut; its food round the camp is
    /// whatever has grown back.
    World roomy(int people, {int cells = 1200}) {
      final w = _grownCopy();
      _people(w, women: people ~/ 3, men: people ~/ 3, children: people ~/ 3);
      _isled(w, cells: cells);
      _taken(w);
      _campAtShore(w, richest: true);
      w.people.tribe!.lastSplit -= People.splitAgain;
      for (var k = 0; k < Nature.stepsPerYear - 1; k++) {
        _step(w);
      }
      return w;
    }

    test('a tribe with food past crowdYears does not', () {
      final w = _grownCopy();
      _people(w, women: 10, men: 10, children: People.splitFrom - 20);
      final t = w.people.tribe!..camp = _richest(w);
      final size = w.land.size, m = w.people.mapOf(w), cx = t.camp % size;
      final cy = t.camp ~/ size;
      // A land of its own, a block round the camp with a lake round it,
      // and a cell of land across the strait west of the camp.
      final lake = <int, Water>{};
      void water(int x, int y) {
        if (x >= 0 && x < size && y >= 0 && y < size && m.walk[y * size + x]) {
          lake[y * size + x] = Water.lake;
        }
      }

      for (var y = cy - 10; y <= cy + 10; y++) {
        for (var x = cx - 4; x <= cx + 25; x++) {
          if (y == cy - 10 || y == cy + 10 || x == cx - 4 || x == cx + 25) {
            water(x, y);
          }
        }
      }
      for (final (x, y) in [
        (cx - 1, cy),
        (cx - 2, cy - 1),
        (cx - 2, cy + 1),
        (cx - 3, cy),
      ]) {
        water(x, y);
      }
      for (var i = 0; i < m.walk.length; i++) {
        if (m.walk[i]) w.nature.forest.dead[i] = 5;
      }
      w.nature.volcano.landChanged(w.land.changed(water: lake));
      t.knowledge.add(Known(Knowing.stone, year: w.year!));
      _taken(w);
      t.lastSplit -= People.splitAgain;
      for (var k = 0; k < Nature.stepsPerYear - 1; k++) {
        _step(w);
      }
      w.people.foodOf(w)!.regrow(100 * Nature.secondsPerYear);
      expect(t.people.length, greaterThanOrEqualTo(People.splitFrom));
      expect(w.people.raftSite(w, t, toEmpty: true), isNotNull);
      // Food for more than crowdYears years, counted as the year ends does.
      final food = w.people.foodOf(w)!..spring = true;
      expect(
        crowded(t, w.people.mapOf(w), food, w.people.fog!.isSeen),
        isFalse,
        reason: 'the setup holds food for the tribe',
      );
      _endYear(w);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, isEmpty);
    });

    test('past an islet too small for a branch it ties another raft', () {
      final w = _crowded(), t = w.people.tribe!;
      _people(w, women: 11, men: 11, children: 11);
      final dead = w.nature.forest.dead, walk = w.people.mapOf(w).walk;
      for (var i = 0; i < walk.length; i++) {
        if (walk[i]) dead[i] = 5;
      }
      // A ready raft to an islet of four cells by the camp: the pieces
      // join, and the islet is empty yet no camp for a branch.
      _archipelago(w, 300, other: 4);
      t.knowledge.add(Known(Knowing.stone, year: w.year!));
      _taken(w);
      final ferry = w.people.crossings.single;
      _campAtShore(w, at: ferry.near);
      _thirdIsle(w, near: ferry.near);
      t.lastSplit -= People.splitAgain;
      for (var k = 0; k < Nature.stepsPerYear - 2; k++) {
        _step(w);
      }
      _cutFood(w, 1.2);
      final m = w.people.mapOf(w);
      expect(m.pieces.id[ferry.far], m.pieces.id[t.camp]);
      expect(emptyIsles(m, t.camp, w.people.tribes), isNotEmpty);
      expect(w.people.raftSite(w, t, toEmpty: true), isNotNull);
      _endYear(w);
      expect(w.people.lives.splits, 0);
      expect(t.raftAt, isNotNull);
      final c = w.people.crossingAt(t.raftAt!)!;
      expect(c, isNot(same(ferry)));
      final k = w.people.mapOf(w);
      expect(k.pieces.id[c.far], isNot(k.pieces.id[t.camp]));
    });

    test('a crowded tribe that holds a raft takes no second site', () {
      final w = roomy(People.splitFrom), t = w.people.tribe!;
      _cutFood(w, 1.2);
      final c = _tied(w);
      final at = t.raftAt;
      // A take-up would start the need again from none.
      t.raftTime = 50;
      _endYear(w);
      expect(t.raftTime, greaterThanOrEqualTo(50));
      expect(t.raftAt, at);
      expect(w.people.crossings, [same(c)]);
    });

    test('a site toward an empty island is chosen over a taken one', () {
      final w = _crowded(), t = w.people.tribe!;
      _isled(w);
      _taken(w);
      _thirdIsle(w);
      final m = w.people.mapOf(w);
      final isles = {
        for (final s in m.shores)
          if (m.pieces.id[s.near] == m.pieces.id[t.camp]) m.isles.id[s.far],
      };
      expect(isles.length, greaterThanOrEqualTo(2));
      final plain = w.people.raftSite(w, t)!;
      expect(w.people.raftSite(w, t, toEmpty: true)!, plain);
      _tribeAt(w, plain.far);
      final site = w.people.raftSite(w, t, toEmpty: true)!;
      expect(_isleOf(w, site.far), isNot(_isleOf(w, plain.far)));
      // The island a tribe goes to is taken too.
      w.people.tribes.last.route.add(site.far);
      final next = w.people.raftSite(w, t, toEmpty: true)!;
      expect(_isleOf(w, next.far), isNot(_isleOf(w, site.far)));
    });

    test('where every island is taken it picks as it did', () {
      final w = _crowded(), t = w.people.tribe!;
      final far = _isled(w);
      _taken(w);
      _tribeAt(w, far);
      final plain = w.people.raftSite(w, t)!;
      expect(w.people.raftSite(w, t, toEmpty: true), plain);
    });

    test('the crowded year draws nothing from random', () {
      final w = _crowded(), b = _crowded();
      _isled(w);
      _isled(b, stone: false);
      _endYear(w);
      _endYear(b);
      expect(w.people.tribe!.raftAt, isNotNull);
      expect(b.people.tribe!.raftAt, isNull);
      expect(w.people.random.state, b.people.random.state);
    });

    test('a world with no site ties nothing and runs as it did', () {
      // Crowded, with stone, and nothing seen across the water: no site,
      // so the new branch is reached at the year's end and does nothing.
      // The control cannot reach it: its people never split.
      final w = _crowded();
      _people(w, women: 20, men: 20, children: 20);
      _isled(w, wood: false, cells: 300);
      _taken(w);
      _campAtShore(w);
      w.people.tribe!.lastSplit -= People.splitAgain;
      final off = _noSplits(w);
      void run(int steps) {
        for (var k = 0; k < steps; k++) {
          for (final x in [w, off]) {
            x.people.fog?.seen.fillRange(0, w.land.size * w.land.size, 0);
            _step(x);
          }
        }
      }

      run(Nature.stepsPerYear - 1);
      final t = w.people.tribe!;
      expect(t.people.length, greaterThanOrEqualTo(People.splitFrom));
      expect(t.knowsStone, isTrue);
      expect(t.raftAt, isNull);
      expect(w.people.fog, isNotNull);
      // The branch is reached: the land feeds no other tribe, by cells or
      // by an empty island.
      final pm = w.people.mapOf(w);
      expect(cellsFeedAnother(pm, t.camp, w.people.tribes), isFalse);
      expect(emptyIsles(pm, t.camp, w.people.tribes), isEmpty);
      expect(jsonEncode(w.people.toJson()), jsonEncode(off.people.toJson()));
      run(1);
      expect(w.people.crossings, isEmpty);
      expect(t.raftAt, isNull);
      expect(w.people.lives.splits, 0);
      expect(jsonEncode(w.people.toJson()), jsonEncode(off.people.toJson()));
      run(5);
      expect(jsonEncode(w.toJson()), jsonEncode(off.toJson()));
    });

    test('once the raft is ready the crowded tribe splits to the island', () {
      final w = _crowded(), t = w.people.tribe!;
      _isled(w, cells: 300);
      _taken(w);
      _campAtShore(w);
      final c = _tied(w)
        ..ready = true
        ..year = w.year;
      t
        ..raftAt = null
        ..lastSplit -= People.splitAgain;
      w.people.crossingsChanged();
      for (var k = 0; k < Nature.stepsPerYear - 1; k++) {
        _step(w);
      }
      _cutFood(w, 1);
      _endYear(w);
      expect(w.people.tribes, hasLength(2));
      expect(w.people.lives.splits, 1);
      expect(_isleOf(w, w.people.tribes.last.route.last), _isleOf(w, c.far));
    });
  });

  group('a hungry tribe goes to tie a raft', () {
    // The tribe of 30 on two islands of 300 cells, its year ended without
    // a split, the food round its camp cut to half a year: it leaves for
    // food. The world and the first cell of the far island.
    (World, int) hungry({bool stone = true, bool small = false}) {
      final w = _grownCopy();
      if (small) _people(w, women: 4, men: 4, children: 4);
      final far = _isled(w, cells: 300, stone: stone);
      _taken(w);
      w.people.tribe!.moveRest = 0;
      _cutFood(w, 0.5);
      return (w, far);
    }

    /// The camp [t] stands at or goes to: the goal of its way, if any.
    int goal(Tribe t) => t.onRoute ? t.route.last : t.camp;

    test('it goes to a camp by a landing toward the empty island', () {
      final (w, far) = hungry();
      final t = w.people.tribe!, camp = t.camp;
      t.raftTime = 7;
      _step(w);
      expect(_left(t, camp), isTrue);
      expect(t.raftAt, isNotNull);
      final c = w.people.crossingAt(t.raftAt!)!;
      expect(c.tribe, t.id);
      expect(c.ready, isFalse);
      expect(_isleOf(w, c.far), _isleOf(w, far));
      expect(
        w.people.mapOf(w).waysTo(goal(t))[c.near],
        lessThanOrEqualTo(Feeding.reach),
      );
      expect(t.raftTime, 0);
      expect(t.knowsRaft, isFalse);
    });

    test('it keeps the site on its way and ties the raft there', () {
      final (w, far) = hungry();
      final t = w.people.tribe!;
      _step(w);
      final c = w.people.crossingAt(t.raftAt!)!;
      for (var k = 0; k < 10 * Nature.stepsPerYear && !c.ready; k++) {
        _step(w);
        if (!c.ready) expect(t.raftAt, c.near, reason: 'step $k');
      }
      expect(c.ready, isTrue);
      expect(t.knowsRaft, isTrue);
      expect(_isleOf(w, c.far), _isleOf(w, far));
    });

    test('without stone it leaves as it did, for no landing', () {
      final (w, _) = hungry(stone: false);
      final t = w.people.tribe!, camp = t.camp;
      _step(w);
      expect(_left(t, camp), isTrue);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, isEmpty);
    });

    test('a tribe below splitFrom does not', () {
      final (w, _) = hungry(small: true);
      final t = w.people.tribe!, camp = t.camp;
      _step(w);
      expect(_left(t, camp), isTrue);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, isEmpty);
    });

    test('not toward an island another tribe holds', () {
      final (w, far) = hungry();
      _tribeAt(w, far);
      final t = w.people.tribe!, camp = t.camp;
      _step(w);
      expect(_left(t, camp), isTrue);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, isEmpty);
    });

    test('not toward an islet no branch could camp on', () {
      final w = _grownCopy();
      final far = _isled(w, cells: 300);
      _taken(w);
      _tribeAt(w, far);
      // No move in the step that makes the islet.
      w.people.tribe!.moveRest = Nature.secondsPerYear;
      _thirdIsle(w);
      final t = w.people.tribe!..moveRest = 0;
      _cutFood(w, 0.5);
      final camp = t.camp;
      _step(w);
      expect(_left(t, camp), isTrue);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, isEmpty);
    });

    test('a site is let go once the goal of the way lies far from it', () {
      final (w, _) = hungry();
      final t = w.people.tribe!;
      _step(w);
      final at = t.raftAt!, m = w.people.mapOf(w);
      final ways = m.waysTo(at);
      final away = [
        for (var i = 0; i < m.walk.length; i++)
          if (m.walk[i] &&
              m.pieces.id[i] == m.pieces.id[at] &&
              ways[i] > Feeding.reach &&
              ways[i] < NatureMap.unreached)
            i,
      ];
      // A stage far off on the way to a goal by the landing: kept.
      final near = goal(t);
      t
        ..camp = away.first
        ..route.clear()
        ..route.add(near);
      w.people.step(w);
      expect(t.raftAt, at);
      // The goal far off: let go, the crossing kept.
      t
        ..route.clear()
        ..route.add(away.last);
      w.people.step(w);
      expect(t.raftAt, isNull);
      expect(w.people.crossingAt(at), isNotNull);
    });
  });

  group('a crowded tribe far from a landing sends a branch', () {
    // Forty-two, or three times [each], on two islands of 1200 cells, the camp far from every
    // landing, a year gone since the land was cut and the food round the
    // camp cut as the year ends: crowded. The world and the first cell of
    // the far island.
    (World, int) distant({
      bool stone = true,
      int each = 14,
      double food = 1.2,
    }) {
      final w = _grownCopy();
      _people(w, women: each, men: each, children: each);
      final far = _isled(w, cells: 1200, stone: stone);
      _taken(w);
      // It keeps to its camp the year through, as a settled tribe does.
      w.people.tribe!
        ..lastSplit -= People.splitAgain
        ..moveRest = 2 * Nature.secondsPerYear;
      for (var k = 0; k < Nature.stepsPerYear - 1; k++) {
        _step(w);
      }
      _cutFood(w, food);
      final t = w.people.tribe!;
      expect(w.people.raftSite(w, t), isNull, reason: 'no landing by the camp');
      expect(t.moving || t.onRoute, isFalse);
      return (w, far);
    }

    /// The camp [t] stands at or goes to: the goal of its way, if any.
    int goal(Tribe t) => t.onRoute ? t.route.last : t.camp;

    bool crossed(World w) =>
        w.chronicle.entries.any((e) => e.event == ChronicleEvent.crossedRaft);

    test('a branch goes to a camp by a landing toward the empty island', () {
      final (w, far) = distant();
      final t = w.people.tribe!, camp = t.camp, n = t.people.length;
      _endYear(w);
      expect(w.people.tribes, hasLength(2));
      expect(w.people.lives.splits, 1);
      expect(t.camp, camp);
      expect(t.raftAt, isNull);
      expect(t.goesOver, isFalse);
      final b = w.people.tribes.last;
      expect(b.people.length + t.people.length, n);
      expect(b.goesOver, isTrue);
      expect(b.raftTime, 0);
      final c = w.people.crossingAt(b.raftAt!)!;
      expect(c.tribe, b.id);
      expect(c.ready, isFalse);
      expect(_isleOf(w, c.far), _isleOf(w, far));
      expect(
        w.people.mapOf(w).waysTo(goal(b))[c.near],
        lessThanOrEqualTo(Feeding.reach),
      );
    });

    test('the branch ties the raft and goes over to the island', () {
      final (w, far) = distant();
      _endYear(w);
      final b = w.people.tribes.last;
      final c = w.people.crossingAt(b.raftAt!)!;
      for (var k = 0; k < 20 * Nature.stepsPerYear && !c.ready; k++) {
        _step(w);
        if (!c.ready) expect(b.raftAt, c.near, reason: 'step $k');
      }
      expect(c.ready, isTrue);
      expect(b.knowsRaft, isTrue);
      expect(b.goesOver, isFalse);
      expect(crossed(w), isTrue);
      expect(_isleOf(w, goal(b)), _isleOf(w, far));
    });

    test('the branch is read back as it was', () {
      final (w, _) = distant();
      _endYear(w);
      final b = _copy(w).people.tribes.last;
      expect(b.goesOver, isTrue);
      expect(b.raftAt, w.people.tribes.last.raftAt);
      expect(Tribe.fromJson(w.people.tribe!.toJson()).goesOver, isFalse);
    });

    test('a branch that lets its site go goes over nowhere', () {
      final (w, _) = distant();
      _endYear(w);
      final b = w.people.tribes.last..raftAt = null;
      _step(w);
      expect(b.goesOver, isFalse);
      expect(crossed(w), isFalse);
    });

    test('no second branch goes to the island a branch goes over to', () {
      final (w, far) = distant(each: 20, food: 0.8);
      _endYear(w);
      final t = w.people.tribe!, b = w.people.tribes.last;
      expect(b.goesOver, isTrue);
      expect(t.people.length, greaterThanOrEqualTo(People.splitFrom));
      t
        ..lastSplit -= People.splitAgain
        ..moveRest = 2 * Nature.secondsPerYear;
      for (var k = 0; k < Nature.stepsPerYear - 1; k++) {
        _step(w);
      }
      expect(w.people.crossingAt(b.raftAt!)!.ready, isFalse);
      _cutFood(w, 1.2);
      _endYear(w);
      expect(w.people.tribes, hasLength(2));
      expect(w.people.crossings, hasLength(1));
      expect(_isleOf(w, w.people.crossings.single.far), _isleOf(w, far));
    });

    test(
      'where the island is taken by the time the raft is ready, it stays',
      () {
        final (w, far) = distant();
        _endYear(w);
        final b = w.people.tribes.last;
        final c = w.people.crossingAt(b.raftAt!)!;
        _tribeAt(w, far);
        for (var k = 0; k < 20 * Nature.stepsPerYear && !c.ready; k++) {
          _step(w);
        }
        expect(c.ready, isTrue);
        expect(b.goesOver, isFalse);
        expect(crossed(w), isFalse);
        expect(_isleOf(w, goal(b)), isNot(_isleOf(w, far)));
      },
    );

    test('without stone no branch goes', () {
      final (w, _) = distant(stone: false);
      _endYear(w);
      expect(w.people.tribes, hasLength(1));
      expect(w.people.crossings, isEmpty);
    });

    test('not toward an island another tribe holds', () {
      final (w, far) = distant();
      _tribeAt(w, far);
      _endYear(w);
      expect(w.people.lives.splits, 0);
      expect(w.people.crossings, isEmpty);
    });
  });

  group('a tribe tying a raft keeps its camp', () {
    // Twelve people, below moveSplitFrom, on two islands with the site
    // taken up; the food round the camp cut to [years] of theirs.
    World tying(double years) {
      final w = _grownCopy();
      _people(w, women: 4, men: 4, children: 4);
      w.people.tribe!
        ..lastSplit = w.year!
        ..moveRest = 0;
      _isled(w, cells: 300);
      _taken(w);
      _campAtShore(w);
      _tied(w);
      w.people.tribe!.moveRest = 0;
      _cutFood(w, years);
      return w;
    }

    test('a site whose wood is gone is let go, the work staying', () {
      final w = tying(1.2), t = w.people.tribe!;
      final c = w.people.crossingAt(t.raftAt!)!..work = 2;
      final f = w.nature.forest, size = w.land.size;
      for (var dy = -People.raftWood; dy <= People.raftWood; dy++) {
        for (var dx = -People.raftWood; dx <= People.raftWood; dx++) {
          final i = c.near + dy * size + dx;
          if (i < 0 || i >= size * size) continue;
          f.tree[i] = null;
          f.dead[i] = 0;
        }
      }
      expect(People.woodBy(w.people.mapOf(w), f, c.near), isNull);
      w.people.step(w);
      expect(t.raftAt, isNull);
      expect(w.people.crossings, [same(c)]);
      expect(c.work, 2);
    });

    test('with food for a year it stays', () {
      final w = tying(1.2), t = w.people.tribe!, camp = t.camp;
      _step(w);
      expect(t.raftAt, isNotNull);
      expect(_left(t, camp), isFalse);
    });

    test('the same camp without a raft is left', () {
      final w = tying(1.2), t = w.people.tribe!, camp = t.camp;
      t.raftAt = null;
      _step(w);
      expect(_left(t, camp), isTrue);
    });

    test('without food for a year it leaves, the work staying', () {
      final w = tying(0.5), t = w.people.tribe!, camp = t.camp;
      final c = w.people.crossingAt(t.raftAt!)!..work = 2;
      _step(w);
      expect(_left(t, camp), isTrue);
      expect(w.people.crossings, [same(c)]);
      expect(c.work, 2);
    });

    test('where it must move it leaves', () {
      // The camp a few steps from the landing and off the water: the tribe
      // must go to the water, with food for a year.
      final w = tying(1.2), t = w.people.tribe!;
      final m = w.people.mapOf(w), drink = w.people.drinkOf(w).steps;
      final ways = m.waysTo(t.raftAt!);
      final camp = [
        for (var i = 0; i < m.walk.length; i++)
          if (m.walk[i] && drink[i] > t.campSteps && ways[i] <= Feeding.reach)
            i,
      ].first;
      t.camp = camp;
      w.people.step(w);
      expect(t.raftAt, isNotNull);
      expect(_left(t, camp), isTrue);
    });
  });
}
