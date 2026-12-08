import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/people/building.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/quarry.dart';
import 'package:saqlume/world/sim/people/settlement.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/walking.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The world of seed [seed] of [preset] stepped to the tick its people
/// came on, the tribe standing at its camp.
World _arrived([Preset preset = Preset.highlands, int seed = 1]) {
  final w = World.create(
    StartConditions(preset: preset, ores: StartConditions.of(preset).ores),
    seed,
  );
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  _stand(w);
  return w;
}

/// The tribe of [w] at its camp, none moving, all well and fed.
void _stand(World w) {
  final t = w.people.tribe!;
  t
    ..moving = false
    ..route.clear()
    ..moveRest = 1e9;
  final size = w.land.size;
  for (final q in t.people) {
    _put(q, t.camp % size + 0.5, t.camp ~/ size + 0.5);
  }
}

/// [q] stands still at ([x], [y]), well and fed.
void _put(Person q, double x, double y) => q
  ..x = x
  ..y = y
  ..px = x
  ..py = y
  ..tx = x
  ..ty = y
  ..rest = 100
  ..hunger = 0
  ..thirst = 0
  ..sick = 0
  ..task = Task.rest;

/// [w] read back from its JSON, as from disk.
World _read(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// [w] stepped on onto [next], as the volcano changes the land: its
/// people step on it.
void _reland(World w, WorldLand next) {
  w.nature.volcano.landChanged(next);
  while (!identical(w.land, next)) {
    w.step();
  }
}

/// The side neighbours of [i] on a map [size] wide, by their number.
List<int> _sides(int i, int size) {
  final x = i % size, y = i ~/ size;
  return [
    if (y > 0) i - size,
    if (x > 0) i - 1,
    if (x < size - 1) i + 1,
    if (y < size - 1) i + size,
  ];
}

/// Where a quarry on [i] of [w] is worked from for the camp of its tribe,
/// by the rules of the design: [i] itself where people walk, else its
/// walkable side neighbour of the fewest ways, the first of equals.
int? _standOf(World w, int i) {
  final m = w.people.mapOf(w), ways = m.waysTo(w.people.tribe!.camp);
  if (m.walk[i]) return i;
  int? best;
  for (final n in _sides(i, m.size)) {
    if (m.walk[n] && (best == null || ways[n] < ways[best])) best = n;
  }
  return best;
}

/// The ways from the camp of [w]'s tribe to where [i] is worked from; a
/// great many where it is worked from nowhere.
int _waysOf(World w, int i) {
  final stand = _standOf(w, i);
  if (stand == null) return 1 << 30;
  return w.people.mapOf(w).waysTo(w.people.tribe!.camp)[stand];
}

/// Whether [i] of [w] may be quarried, by the rules of the design, the
/// reach from the camp aside.
bool _breakable(World w, int i) {
  final land = w.land;
  return (land.ground[i] == Ground.rock || land.ground[i] == Ground.mountain) &&
      land.water[i] == Water.none &&
      w.nature.forest.lava[i] <= 0 &&
      w.nature.volcano.heat[i] <= 0 &&
      w.people.fog!.isSeen(i) &&
      !w.people.worked.contains(i) &&
      w.people.quarryAt(i) == null;
}

/// Whether a vein lies in the ground of [i] of [w].
bool _vein(World w, int i) => w.land.deposit[i]?.kind == DepositKind.vein;

/// Whether [a] of [w] is a better place to quarry than [b], by the rules
/// of the design: a vein before plain rock, then the fewer ways.
bool _before(World w, int a, int b) =>
    _vein(w, a) != _vein(w, b) ? _vein(w, a) : _waysOf(w, a) < _waysOf(w, b);

/// The cell a tribe of [w] quarries, by the rules of the design: of the
/// breakable cells worked from within [Feeding.reach] ways of the camp,
/// those with a vein first, the nearest, the first of equals; null where
/// there is none.
int? _site(World w) {
  int? best;
  for (var i = 0; i < w.land.size * w.land.size; i++) {
    if (!_breakable(w, i) || _waysOf(w, i) > Feeding.reach) continue;
    if (best == null || _before(w, i, best)) best = i;
  }
  return best;
}

/// The breakable cells of [w] worked from within reach of its camp.
List<int> _sites(World w) => [
  for (var i = 0; i < w.land.size * w.land.size; i++)
    if (_breakable(w, i) && _waysOf(w, i) <= Feeding.reach) i,
];

/// The first world of [preset] from seed 1 on with rock to quarry by its
/// camp, on [least] cells or more.
World _withSite([Preset preset = Preset.highlands, int least = 1]) {
  for (var seed = 1; ; seed++) {
    final w = _arrived(preset, seed);
    var sites = 0;
    for (var i = 0; i < w.land.size * w.land.size; i++) {
      if (_breakable(w, i) && _waysOf(w, i) <= Feeding.reach) sites++;
    }
    if (sites >= least) return w;
  }
}

void _places() {
  test('a quarry is worked on rock people walk, or beside a mountain', () {
    final w = _withSite();
    final m = w.people.mapOf(w), ways = m.waysTo(w.people.tribe!.camp);
    final size = m.size, ground = w.land.ground;
    final rock = [
      for (var i = 0; i < size * size; i++)
        if (Quarry.breakable(ground[i]) && m.walk[i]) i,
    ];
    final beside = [
      for (var i = 0; i < size * size; i++)
        if (Quarry.breakable(ground[i]) &&
            !m.walk[i] &&
            _sides(i, size).any((n) => m.walk[n]))
          i,
    ];
    final within = [
      for (var i = 0; i < size * size; i++)
        if (Quarry.breakable(ground[i]) &&
            _sides(i, size).every((n) => !m.walk[n]) &&
            !m.walk[i])
          i,
    ];
    expect(rock, isNotEmpty);
    expect(beside, isNotEmpty);
    expect(within, isNotEmpty);
    for (final i in rock.take(20)) {
      expect(People.quarryStand(m, i, ways), i);
    }
    for (final i in beside.take(50)) {
      expect(People.quarryStand(m, i, ways), _standOf(w, i), reason: '$i');
    }
    for (final i in within.take(20)) {
      expect(People.quarryStand(m, i, ways), isNull);
    }
    expect(Quarry.breakable(Ground.rock), isTrue);
    expect(Quarry.breakable(Ground.mountain), isTrue);
    for (final g in [
      Ground.meadow,
      Ground.sand,
      Ground.earthHill,
      Ground.ash,
      Ground.silt,
    ]) {
      expect(Quarry.breakable(g), isFalse);
    }
  });

  test('the site: the nearest rock worked from near, the first of equals', () {
    for (final preset in [Preset.highlands, Preset.midlands, Preset.desert]) {
      final w = _withSite(preset);
      expect(
        w.people.quarrySite(w, w.people.tribe!.camp),
        _site(w),
        reason: '$preset',
      );
    }
  });

  test('the site: a vein within reach before nearer rock', () {
    final w = _withSite(Preset.highlands, 10);
    final camp = w.people.tribe!.camp;
    // Plain rock everywhere near, the nearest is the site.
    for (final i in _sites(w)) {
      if (_vein(w, i)) _layAt(w, i, null);
    }
    final near = _site(w)!;
    expect(w.people.quarrySite(w, camp), near);
    // A vein farther off, still within reach, comes first.
    final sites = _sites(w)
      ..sort((a, b) => _waysOf(w, a).compareTo(_waysOf(w, b)));
    final far = sites.last, farther = sites[sites.length - 2];
    expect(_waysOf(w, far), greaterThan(_waysOf(w, near)));
    _layAt(w, far, const Deposit(Ore.copper, DepositKind.vein));
    expect(w.people.quarrySite(w, camp), far);
    // Of two veins the nearer; salt in a vein is a vein too; an outcrop
    // is plain rock.
    _layAt(w, farther, const Deposit(Ore.salt, DepositKind.vein));
    final (a, b) = (_waysOf(w, farther), _waysOf(w, far));
    expect(
      w.people.quarrySite(w, camp),
      a < b || a == b && farther < far ? farther : far,
    );
    expect(w.people.quarrySite(w, camp), _site(w));
    _layAt(w, far, const Deposit(Ore.copper, DepositKind.outcrop));
    _layAt(w, farther, null);
    expect(w.people.quarrySite(w, camp), near);
  });

  test('no site under the fog, on water, under lava, worked or quarried', () {
    final w = _withSite(Preset.highlands, 10);
    final people = w.people;
    void skips(void Function(int) spoil) {
      final before = _site(w)!;
      spoil(before);
      final camp = people.tribe!.camp;
      expect(people.quarrySite(w, camp), isNot(before));
      expect(people.quarrySite(w, camp), _site(w));
    }

    skips((i) => people.fog!.seen[i] = 0);
    skips((i) => w.nature.forest.lava[i] = 1);
    skips(people.worked.add);
    skips((i) => people.quarries.add(Quarry(cell: i)));
    skips((i) {
      _reland(w, w.land.changed(water: {i: Water.lake}));
      _stand(w);
    });
  });

  test('no site where all rock near is worked', () {
    final w = _withSite();
    for (var i = _site(w); i != null; i = _site(w)) {
      w.people.worked.add(i);
    }
    expect(w.people.quarrySite(w, w.people.tribe!.camp), isNull);
  });

  test('a quarry near serves the camp; one is made only when asked', () {
    final w = _withSite();
    final t = w.people.tribe!;
    expect(w.people.quarryFor(w, t), isNull);
    expect(w.people.quarries, isEmpty);
    final site = _site(w)!;
    final made = w.people.quarryFor(w, t, make: true)!;
    expect(made.cell, site);
    expect(w.people.quarries, [made]);
    expect(w.people.quarryFor(w, t, make: true), same(made));
    expect(w.people.quarries, hasLength(1));
    // Another camp as near the rock is served by the same quarry.
    final stand = _standOf(w, site)!;
    t.camp = stand;
    expect(w.people.quarryFor(w, t, make: true), same(made));
    expect(w.people.quarries, hasLength(1));
  });

  test('a quarry out of reach of the camp does not serve it', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final m = w.people.mapOf(w), ways = m.waysTo(t.camp);
    final far = [
      for (var i = 0; i < ways.length; i++)
        if (Quarry.breakable(w.land.ground[i]) &&
            m.walk[i] &&
            ways[i] > Feeding.reach)
          i,
    ].first;
    w.people.quarries.add(Quarry(cell: far));
    expect(w.people.quarryFor(w, t), isNull);
  });
}

/// The breakable side neighbours of [q]'s cell worked from within reach of
/// the camp of [w]'s tribe.
List<int> _next(World w, Quarry q) => [
  for (final n in _sides(q.cell, w.land.size))
    if (_breakable(w, n) && _waysOf(w, n) <= Feeding.reach) n,
];

void _workingOut() {
  test('worked out, a quarry goes on to the nearest rock beside it', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final q = w.people.quarryFor(w, t, make: true)!;
    // A quarry with rock beside it within reach.
    var tries = 0;
    while (_next(w, q).isEmpty) {
      w.people.worked.add(q.cell);
      q.cell = _site(w)!;
      expect(++tries, lessThan(50));
    }
    final from = q.cell;
    final next = _next(w, q);
    var nearest = next.first;
    for (final n in next) {
      if (_before(w, n, nearest)) nearest = n;
    }
    q
      ..taken = People.quarryDepth
      ..work = 3;
    w.people.workOut(w, q, t.camp);
    expect(w.people.worked, contains(from));
    expect(q.cell, nearest);
    expect(q.taken, 0);
    expect(q.work, 0);
    expect(w.people.quarries, [q]);
  });

  test('worked out, a quarry goes on to a vein beside before plain rock', () {
    final w = _withSite(Preset.highlands, 10);
    final t = w.people.tribe!;
    final q = w.people.quarryFor(w, t, make: true)!;
    // A quarry with two rocks or more beside it within reach.
    var tries = 0;
    while (_next(w, q).length < 2) {
      w.people.worked.add(q.cell);
      q.cell = _site(w)!;
      expect(++tries, lessThan(50));
    }
    final next = _next(w, q);
    for (final n in next) {
      if (_vein(w, n)) _layAt(w, n, null);
    }
    var nearest = next.first;
    for (final n in next) {
      if (_waysOf(w, n) < _waysOf(w, nearest)) nearest = n;
    }
    final vein = next.lastWhere((n) => n != nearest);
    _layAt(w, vein, const Deposit(Ore.tin, DepositKind.vein));
    q.taken = People.quarryDepth;
    w.people.workOut(w, q, t.camp);
    expect(q.cell, vein);
  });

  test('worked out with no rock beside it, a quarry is gone', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final q = w.people.quarryFor(w, t, make: true)!;
    final from = q.cell;
    w.people.worked.addAll(_next(w, q));
    final worked = [...w.people.worked];
    w.people.workOut(w, q, t.camp);
    expect(w.people.quarries, isEmpty);
    expect(w.people.worked, [...worked, from]);
  });
}

void _kept() {
  test('a quarry under water is gone; worked rock no more rock too', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final q = w.people.quarryFor(w, t, make: true)!;
    final worked = _site(w)!;
    final kept = [
      for (var i = 0; i < w.land.size * w.land.size; i++)
        if (_breakable(w, i) && i != worked) i,
    ].first;
    w.people.worked.addAll([worked, kept]);
    _reland(
      w,
      w.land.changed(
        water: {q.cell: Water.lake},
        ground: {worked: Ground.meadow},
      ),
    );
    expect(w.people.quarries, isEmpty);
    expect(w.people.worked, [kept]);
  });

  test('a quarry under lava or a glow is gone at once', () {
    for (final glow in [false, true]) {
      final w = _withSite();
      final q = w.people.quarryFor(w, w.people.tribe!, make: true)!;
      if (glow) {
        w.nature.volcano.heat[q.cell] = 1;
      } else {
        w.nature.forest.lava[q.cell] = 1;
      }
      w.people.step(w);
      expect(w.people.quarries, isEmpty, reason: glow ? 'glow' : 'lava');
    }
  });

  test('quarries and worked rock read back; none written where none', () {
    final w = _withSite();
    expect(w.toJson()['people'], isNot(contains('quarries')));
    expect(w.toJson()['people'], isNot(contains('worked')));
    final t = w.people.tribe!;
    final q = w.people.quarryFor(w, t, make: true)!
      ..taken = 5
      ..work = 1.5;
    final other = Quarry(cell: _site(w)!);
    w.people
      ..quarries.add(other)
      ..worked.addAll([7, 3]);
    final read = _read(w).people;
    expect([for (final r in read.quarries) r.cell], [q.cell, other.cell]);
    expect(read.quarries.first.taken, 5);
    expect(read.quarries.first.work, 1.5);
    expect(read.quarries.last.taken, 0);
    expect(read.worked, [7, 3]);
    expect(Quarry.fromJson({'cell': 4}).taken, 0);
  });
}

/// The tribe of [w] knows stone and dwellings, and a hut of its own
/// stands whole at its camp; the hut.
Dwelling _housed(World w) {
  final t = w.people.tribe!;
  t.knowledge
    ..add(Known(Knowing.stone, year: w.year!))
    ..add(Known(Knowing.shelter, year: w.year!));
  final d = Dwelling(
    cell: t.camp,
    tribe: t.id,
    frame: Frame.poles,
    done: 1,
    builtYear: w.year!,
  );
  w.people.dwellings.add(d);
  return d;
}

/// The notes of the quarry learnt in [notes].
List<NatureNote> _learnt(List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == ChronicleEvent.learnedQuarry) n,
];

void _knowing() {
  test('a tribe housed by the rock gathers the need, a step at a time', () {
    final w = _withSite();
    final t = w.people.tribe!;
    _housed(w);
    w.people.step(w);
    expect(t.quarryTime, closeTo(Nature.stepSeconds, 1e-9));
    _stand(w);
    w.people.step(w);
    expect(t.quarryTime, closeTo(2 * Nature.stepSeconds, 1e-9));
  });

  test('no need with no roof whole, on the way, or no rock near', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final hut = _housed(w)..done = 0.5;
    w.people.step(w);
    expect(t.quarryTime, 0, reason: 'no roof whole');
    hut.done = 1;
    _stand(w);
    // On the way to the camp: the tribe moves while one walks to it.
    final size = w.land.size;
    t.moving = true;
    final ways = w.people.mapOf(w).waysTo(t.camp);
    final from = [
      for (var i = 0; i < ways.length; i++)
        if (ways[i] == 3) i,
    ].first;
    _put(t.people.first, from % size + 0.5, from ~/ size + 0.5);
    t.people.first
      ..task = Task.move
      ..rest = 0
      ..tx = t.camp % size + 0.5
      ..ty = t.camp ~/ size + 0.5;
    w.people.step(w);
    expect(t.moving, isTrue);
    expect(t.quarryTime, 0, reason: 'moving');
    _stand(w);
    t.route.add(t.camp);
    w.people.step(w);
    expect(t.quarryTime, 0, reason: 'on a route');
    _stand(w);
    for (var i = _site(w); i != null; i = _site(w)) {
      w.people.worked.add(i);
    }
    w.people.step(w);
    expect(t.quarryTime, 0, reason: 'no rock near');
  });

  test('the quarry comes once, with stone, dwellings and the need', () {
    final w = _withSite();
    final t = w.people.tribe!..quarryTime = People.quarryNeed;
    w.people.dwellings.add(
      Dwelling(
        cell: t.camp,
        tribe: t.id,
        frame: Frame.poles,
        done: 1,
        builtYear: w.year!,
      ),
    );
    expect(_learnt(w.people.step(w)), isEmpty, reason: 'no stone');
    _stand(w);
    t.knowledge.add(Known(Knowing.stone, year: w.year!));
    expect(_learnt(w.people.step(w)), isEmpty, reason: 'no dwellings');
    _stand(w);
    t.knowledge.add(Known(Knowing.shelter, year: w.year!));
    final notes = _learnt(w.people.step(w));
    expect(notes, hasLength(1));
    expect(t.knowsQuarry, isTrue);
    expect(t.quarryTime, 0);
    expect(t.knowledge.entries.where((k) => k.what == Knowing.quarry), [
      isA<Known>().having((k) => k.year, 'year', w.year),
    ]);
    for (var k = 0; k < 3; k++) {
      _stand(w);
      expect(_learnt(w.people.step(w)), isEmpty);
      expect(t.quarryTime, 0, reason: 'no need once known');
    }
  });

  test('the quarry sent by another tribe clears the need that year', () {
    final w = _arrived(Preset.delta);
    final t = w.people.tribe!..quarryTime = 50;
    w.people.sent.send(t.id, w.year!, Known(Knowing.quarry, year: w.year!));
    w.people.year(w, w.year!);
    expect(t.knowsQuarry, isTrue);
    expect(t.quarryTime, 0);
    _stand(w);
    w.people.step(w);
    expect(w.people.quarries, isEmpty, reason: 'no rock in the delta');
  });

  test('the need and the knowing draw nothing', () {
    final a = _withSite(), b = _withSite();
    _housed(a);
    _housed(b);
    a.people.tribe!.quarryTime = People.quarryNeed;
    for (var k = 0; k < 3; k++) {
      a.people.step(a);
      b.people.step(b);
    }
    expect(a.people.tribe!.knowsQuarry, isTrue);
    expect(b.people.tribe!.knowsQuarry, isFalse);
    expect(a.people.random.state, b.people.random.state);
  });

  test('the need and the knowing read back', () {
    final w = _withSite();
    final t = w.people.tribe!;
    expect(t.toJson().containsKey('quarryTime'), isFalse);
    t
      ..quarryTime = 12.5
      ..knowledge.add(const Known(Knowing.quarry, year: 9));
    final back = _read(w).people.tribe!;
    expect(back.quarryTime, 12.5);
    expect(back.knowsQuarry, isTrue);
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>
      ..remove('quarryTime');
    expect(Tribe.fromJson(json).quarryTime, 0);
  });
}

/// The tribe of [w], by rock, knowing the quarry, under roofs of its own
/// enough for all ([People.hutPeople] to each), stood at its camp long
/// enough to work ([People.shelterStay]), not to scout; the quarry that
/// serves it.
Quarry _quarrier(World w) {
  final t = w.people.tribe!;
  _housed(w);
  while (w.people.dwellingsAt(t.camp).length * People.hutPeople <
      t.people.length) {
    w.people.dwellings.add(
      Dwelling(
        cell: t.camp,
        tribe: t.id,
        frame: Frame.bones,
        done: 1,
        builtYear: w.year!,
      ),
    );
  }
  t
    ..knowledge.add(Known(Knowing.quarry, year: w.year!))
    ..atCamp = People.shelterStay
    ..scoutRest = 1e9;
  _stand(w);
  return w.people.quarryFor(w, t, make: true)!;
}

/// Where [q] is worked from for the camp of [w]'s tribe.
int _standAt(World w, Quarry q) {
  final m = w.people.mapOf(w);
  return People.quarryStand(m, q.cell, m.waysTo(w.people.tribe!.camp))!;
}

void _quarrying() {
  test('stone is wanted under roofs enough with a hut to put in stone', () {
    final w = _withSite();
    _quarrier(w);
    final t = w.people.tribe!, people = w.people;
    expect(people.wantsStone(t), isTrue);
    final own = people.dwellingsAt(t.camp).toList();
    own.first.done = 0.5;
    expect(people.wantsStone(t), isFalse, reason: 'one being built');
    own.first.done = 1;
    people.dwellings.remove(own.last);
    expect(people.wantsStone(t), isFalse, reason: 'roofs short');
    people.dwellings.add(own.last);
    for (final d in own) {
      d.frame = Frame.stone;
    }
    expect(people.wantsStone(t), isFalse, reason: 'all of stone');
    own.first.frame = Frame.poles;
    expect(people.wantsStone(t), isTrue);
  });

  test('stone is not wanted by a tribe that does not quarry', () {
    final w = _withSite();
    _quarrier(w);
    final t = w.people.tribe!;
    final unknowing = Tribe(
      people: t.people,
      camp: t.camp,
      arrivedYear: t.arrivedYear,
      arrivedCount: t.arrivedCount,
      id: t.id,
      knowledge: Knowledge()
        ..add(Known(Knowing.stone, year: w.year!))
        ..add(Known(Knowing.shelter, year: w.year!)),
    );
    expect(w.people.wantsStone(unknowing), isFalse);
  });

  test('a grown one, fed, at the camp, goes to quarry; not past need', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    final quarrying = w.people.quarryingOf(w, t, q);
    final r = w.people.random, state = r.state;
    final child = t.people.firstWhere((p) => p.child);
    expect(quarrying.send(child, r), isFalse);
    expect(r.state, state);
    final grown = t.people.where((p) => !p.child).toList();
    expect(grown.length, greaterThan(People.quarryHands));
    for (var k = 0; k < People.quarryHands; k++) {
      expect(quarrying.send(grown[k], r), isTrue);
      expect(grown[k].task, Task.quarry);
      expect(cellAt(grown[k].tx, grown[k].ty, w.land.size), _standAt(w, q));
    }
    final fourth = grown[People.quarryHands];
    final before = r.state;
    expect(quarrying.send(fourth, r), isFalse, reason: 'three at it');
    expect(r.state, before);
    for (final p in grown) {
      p.task = Task.rest;
    }
    t.stones = People.houseStones;
    expect(quarrying.send(fourth, r), isFalse, reason: 'stone enough');
    t.stones = 0;
    fourth.hunger = Feeding.hungry + 1;
    expect(quarrying.send(fourth, r), isFalse, reason: 'hungry');
    fourth.hunger = 0;
    t.atCamp = 0;
    expect(quarrying.send(fourth, r), isFalse, reason: 'just come');
    t
      ..atCamp = People.shelterStay
      ..moving = true;
    expect(quarrying.send(fourth, r), isFalse, reason: 'moving');
    expect(r.state, before);
  });

  test('at the quarry a bout of work counts; a load goes to the tribe', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    final quarrying = w.people.quarryingOf(w, t, q);
    final p = t.people.firstWhere((p) => !p.child);
    final size = w.land.size, stand = _standAt(w, q);
    _put(p, stand % size + 0.5, stand ~/ size + 0.5);
    p.task = Task.quarry;
    expect(quarrying.arrive(p, w.people.random), isTrue);
    expect(q.work, People.quarryBout);
    expect(p.rest, People.quarryBout);
    expect(p.task, Task.quarry);
    expect(cellAt(p.tx, p.ty, size), stand);
    expect(t.stones, 0);
    while (q.work + People.quarryBout < People.quarryWork - 1e-9) {
      quarrying.arrive(p, w.people.random);
    }
    quarrying.arrive(p, w.people.random);
    expect(q.work, 0);
    expect(q.taken, People.stoneLoad);
    expect(t.stones, People.stoneLoad);
    expect(quarrying.loads, [q.cell]);
    expect(p.task, Task.quarry, reason: 'more stone wanted');
    p
      ..hunger = Feeding.hungry + 1
      ..pack = 0;
    quarrying.arrive(p, w.people.random);
    expect(p.task, Task.home, reason: 'hungry, nothing to eat');
  });

  test('stone enough, or the quarry gone, they go home', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((p) => !p.child);
    final size = w.land.size, stand = _standAt(w, q);
    _put(p, stand % size + 0.5, stand ~/ size + 0.5);
    p.task = Task.quarry;
    t.stones = People.houseStones - People.stoneLoad;
    q.work = People.quarryWork - People.quarryBout;
    w.people.quarryingOf(w, t, q).arrive(p, w.people.random);
    expect(t.stones, People.houseStones);
    expect(p.task, Task.home);
    t.stones = 0;
    p.task = Task.quarry;
    _put(p, stand % size + 0.5, stand ~/ size + 0.5);
    p.task = Task.quarry;
    w.people.quarries.remove(q);
    w.people.quarryingOf(w, t, q).arrive(p, w.people.random);
    expect(p.task, Task.home, reason: 'the quarry gone');
    expect(t.stones, 0);
  });

  test('none is sent once stone is no longer wanted or the quarry gone', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    final quarrying = w.people.quarryingOf(w, t, q);
    final r = w.people.random, state = r.state;
    final p = t.people.firstWhere((p) => !p.child);
    // A house of stone begun in this step: stone is wanted no more.
    final own = w.people.dwellingsAt(t.camp).first..done = 0.5;
    expect(quarrying.send(p, r), isFalse, reason: 'a house being built');
    own.done = 1;
    w.people.quarries.remove(q);
    expect(quarrying.send(p, r), isFalse, reason: 'the quarry gone');
    expect(p.task == Task.quarry, isFalse);
    expect(r.state, state);
  });

  test('a quarrier come where no quarrying is this step goes home', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((p) => !p.child);
    final size = w.land.size, stand = _standAt(w, q);
    _put(p, stand % size + 0.5, stand ~/ size + 0.5);
    p
      ..task = Task.quarry
      ..rest = 0;
    walkPeople(
      t,
      w.people.mapOf(w),
      Nature.stepSeconds,
      WorldRandom(2),
      food: null,
    );
    expect(p.task, Task.home);
    expect(cellAt(p.tx, p.ty, size), t.camp);
  });

  test('one quarry of two tribes: the load to the one who broke it, the '
      'quarry moved on once', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    final grown = t.people.where((p) => !p.child).toList();
    final other = grown[1];
    t.people.remove(other);
    final u = Tribe(
      people: [other],
      camp: t.camp,
      arrivedYear: t.arrivedYear,
      arrivedCount: 1,
      id: t.id + 1,
    );
    w.people.tribes.add(u);
    final size = w.land.size, stand = _standAt(w, q), from = q.cell;
    for (final p in [grown[0], other]) {
      _put(p, stand % size + 0.5, stand ~/ size + 0.5);
      p.task = Task.quarry;
    }
    q
      ..taken = People.quarryDepth - People.stoneLoad
      ..work = People.quarryWork - People.quarryBout;
    w.people.quarryingOf(w, t, q).arrive(grown[0], w.people.random);
    w.people.quarryingOf(w, u, q).arrive(other, w.people.random);
    expect(t.stones, People.stoneLoad);
    expect(u.stones, 0);
    expect(w.people.worked, [from]);
    expect(
      w.people.quarries.map((q) => q.cell).toSet().length,
      w.people.quarries.length,
    );
    expect(w.people.quarries.where((o) => o.cell == from), isEmpty);
    final still =
        w.people.quarries.contains(q) &&
        cellAt(other.x, other.y, size) == _standAt(w, q);
    expect(other.task, still ? Task.quarry : Task.home);
  });

  test('the last load of a cell works it out at once', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((p) => !p.child);
    final size = w.land.size, stand = _standAt(w, q), from = q.cell;
    _put(p, stand % size + 0.5, stand ~/ size + 0.5);
    p.task = Task.quarry;
    q
      ..taken = People.quarryDepth - People.stoneLoad
      ..work = People.quarryWork - People.quarryBout;
    w.people.quarryingOf(w, t, q).arrive(p, w.people.random);
    expect(w.people.worked, [from]);
    expect(q.cell == from, isFalse);
  });

  test('one rested at the camp quarries before they build', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    // Building would take them too: the fence of their settlement wants
    // poles. A dwelling being built would not do: stone is not wanted
    // then, and none is sent to quarry.
    t.knowledge.add(Known(Knowing.fence, year: w.year!));
    w.people.settlements.add(
      Settlement(
        cell: t.camp,
        tribe: t.id,
        name: t.name,
        founded: w.year!,
        lived: w.year!,
      ),
    );
    w.people.year(w, w.year!);
    _stand(w);
    t.atCamp = People.shelterStay;
    expect(w.people.wantsStone(t), isTrue);
    final probe = t.people.firstWhere((p) => !p.child);
    final building = w.people.buildingOf(w, t);
    expect(building.send(probe, WorldRandom(1)), isTrue);
    _stand(w);
    final p = t.people.firstWhere((p) => !p.child)..rest = 1e-6;
    walkPeople(
      t,
      w.people.mapOf(w),
      Nature.stepSeconds,
      WorldRandom(2),
      food: null,
      building: building,
      quarrying: w.people.quarryingOf(w, t, q),
    );
    expect(p.task, Task.quarry);
  });

  test('no quarrying at a camp with no rock near, the stone kept', () {
    final w = _withSite();
    _quarrier(w);
    final t = w.people.tribe!..stones = 3;
    w.people.quarries.clear();
    // All the rock of the land worked out, seen or not: walking out,
    // people see more of it.
    for (var i = 0; i < w.land.size * w.land.size; i++) {
      if (Quarry.breakable(w.land.ground[i])) w.people.worked.add(i);
    }
    for (final p in t.people) {
      p.rest = 1e-6;
    }
    for (var k = 0; k < 20; k++) {
      w.people.step(w);
      expect(t.people.where((p) => p.task == Task.quarry), isEmpty);
    }
    expect(w.people.quarries, isEmpty);
    expect(t.stones, 3);
  });

  test('a world read back amid the quarrying goes on as it would have', () {
    final w = _withSite();
    _quarrier(w);
    for (final p in w.people.tribe!.people) {
      p.rest = 0.1;
    }
    for (var k = 0; k < 60; k++) {
      w.people.step(w);
    }
    expect(w.people.quarries.single.work + w.people.tribe!.stones, isPositive);
    final back = _read(w);
    for (var k = 0; k < 40; k++) {
      w.people.step(w);
      back.people.step(back);
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
    final json =
        jsonDecode(jsonEncode(w.people.tribe!.toJson())) as Map<String, Object?>
          ..remove('stones');
    expect(Tribe.fromJson(json).stones, 0);
  });
}

/// The tribe of [w] as [_quarrier] leaves it, with the stone and the
/// hides of a house of stone; the building at its camp, the quarry near.
/// No wood stands near the camp ([_clearWood]), so a house of stone is
/// roofed with a hide; with [wood], a tree stands by it ([_plantWood]).
Building _mason(World w, {bool wood = false}) {
  _quarrier(w);
  final t = w.people.tribe!
    ..stones = People.houseStones
    ..hides = People.stoneHides;
  _clearWood(w);
  if (wood) _plantWood(w);
  return w.people.buildingOf(w, t);
}

/// Every tree and dead trunk within [Feeding.reach] of the camp of [w] cut.
void _clearWood(World w) {
  final t = w.people.tribe!;
  final size = w.land.size, cx = t.camp % size, cy = t.camp ~/ size;
  final forest = w.nature.forest;
  for (var y = cy - Feeding.reach; y <= cy + Feeding.reach; y++) {
    for (var x = cx - Feeding.reach; x <= cx + Feeding.reach; x++) {
      if (x < 0 || y < 0 || x >= size || y >= size) continue;
      forest.tree[y * size + x] = null;
      forest.dead[y * size + x] = 0;
    }
  }
}

/// A birch on the first side neighbour of the camp of [w] people walk;
/// its cell, the wood near the camp ([Building.woodNear]).
int _plantWood(World w) {
  final camp = w.people.tribe!.camp, m = w.people.mapOf(w);
  final cell = _sides(camp, m.size).firstWhere((n) => m.walk[n]);
  w.nature.forest
    ..tree[cell] = Tree.birch
    ..age[cell] = 10;
  expect(Building.woodNear(m, w.nature.forest, camp), cell);
  return cell;
}

/// [p] of [w]'s tribe come to [cell] on a work on its dwelling.
void _cameTo(World w, Person p, int cell) {
  final size = w.land.size;
  _put(p, cell % size + 0.5, cell ~/ size + 0.5);
  p.task = Task.build;
}

/// The dwelling of [w]'s tribe being built at its camp, if any.
Dwelling? _begun(World w) {
  final t = w.people.tribe!;
  return w.people
      .dwellingsAt(t.camp)
      .where((d) => d.tribe == t.id && !d.standing)
      .firstOrNull;
}

/// [p] of [w]'s tribe at the camp, a work on its dwelling over within
/// the next step.
void _atWork(World w, Person p) {
  final t = w.people.tribe!, size = w.land.size;
  _put(p, t.camp % size + 0.5, t.camp ~/ size + 0.5);
  p
    ..task = Task.build
    ..rest = Nature.stepSeconds / 2;
}

void _stoneHouse() {
  test('roofs short, they build of poles or bone, stone or not', () {
    final w = _withSite();
    _mason(w);
    final t = w.people.tribe!..hides = 100;
    final own = w.people.dwellingsAt(t.camp).toList();
    w.people.dwellings.removeWhere((d) => identical(d, own.last));
    final p = t.people.firstWhere((p) => !p.child);
    expect(w.people.buildingOf(w, t).send(p, WorldRandom(1)), isTrue);
    expect(_begun(w)!.frame, isNot(Frame.stone));
    expect(t.stones, People.houseStones);
  });

  test('with stone and hides by a quarry they begin a house of stone', () {
    final w = _withSite();
    final building = _mason(w);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((p) => !p.child);
    expect(building.send(p, WorldRandom(1)), isTrue);
    final d = _begun(w)!;
    expect(d.frame, Frame.stone);
    expect(t.stones, 0);
    expect(t.hides, 0);
    expect(p.task, Task.build);
    expect(cellAt(p.tx, p.ty, w.land.size), t.camp);
  });

  test('stone or hides short, or no quarry near, no house of stone', () {
    final w = _withSite();
    _mason(w);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((p) => !p.child);
    t.stones = People.houseStones - 1;
    expect(w.people.buildingOf(w, t).send(p, WorldRandom(1)), isFalse);
    t
      ..stones = People.houseStones
      ..hides = People.stoneHides - 1;
    expect(w.people.buildingOf(w, t).send(p, WorldRandom(1)), isFalse);
    t.hides = People.stoneHides;
    w.people.quarries.clear();
    expect(w.people.buildingOf(w, t).send(p, WorldRandom(1)), isFalse);
    expect(_begun(w), isNull);
    expect(t.stones, People.houseStones);
  });

  test('works at the camp raise it, and it takes the place of a hut', () {
    final w = _withSite();
    final building = _mason(w);
    final t = w.people.tribe!;
    final strange = Dwelling(
      cell: t.camp,
      tribe: t.id + 1,
      frame: Frame.poles,
      done: 1,
      builtYear: 0,
    );
    w.people.dwellings.insert(0, strange);
    final own = [
      for (final d in w.people.dwellingsAt(t.camp))
        if (d.tribe == t.id) d,
    ];
    final p = t.people.firstWhere((p) => !p.child);
    building.send(p, WorldRandom(1));
    final house = _begun(w)!;
    for (var k = 1; k < People.stoneTrips; k++) {
      building.worked(p, WorldRandom(1));
      expect(house.standing, isFalse);
      expect(building.finished, isEmpty);
    }
    building.worked(p, WorldRandom(1));
    expect(house.standing, isTrue);
    expect(building.finished, [house]);
    expect(w.people.dwellings.contains(own.first), isFalse);
    expect(w.people.dwellings.contains(strange), isTrue);
    for (final d in own.skip(1)) {
      expect(w.people.dwellings.contains(d), isTrue);
    }
  });

  test('a house of stone keeps the years lived in the hut it replaces, '
      'so the camp is no further from a settlement', () {
    final w = _withSite();
    final building = _mason(w);
    final t = w.people.tribe!;
    final own = [
      for (final d in w.people.dwellingsAt(t.camp))
        if (d.tribe == t.id) d,
    ];
    own.first.lived = 4.5 * Nature.secondsPerYear;
    final p = t.people.firstWhere((p) => !p.child);
    building.send(p, WorldRandom(1));
    final house = _begun(w)!..lived = .5 * Nature.secondsPerYear;
    for (var k = 0; k < People.stoneTrips; k++) {
      building.worked(p, WorldRandom(1));
    }
    expect(house.standing, isTrue);
    expect(w.people.dwellings.contains(own.first), isFalse);
    expect(house.lived, 4.5 * Nature.secondsPerYear);
  });

  test('the first house of stone of a tribe goes to the chronicle', () {
    final w = _withSite();
    _mason(w);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((p) => !p.child);
    w.people.buildingOf(w, t).send(p, WorldRandom(1));
    final house = _begun(w)!..done = 1 - 1 / People.stoneTrips;
    _atWork(w, p);
    final notes = w.people.step(w);
    expect(house.standing, isTrue);
    expect(t.stoneHouses, 1);
    expect(
      notes.where((n) => n.event == ChronicleEvent.builtStoneHouse),
      hasLength(1),
    );
    t
      ..stones = People.houseStones
      ..hides = People.stoneHides;
    _stand(w);
    w.people.buildingOf(w, t).send(p, WorldRandom(1));
    final second = _begun(w)!..done = 1 - 1 / People.stoneTrips;
    expect(second.frame, Frame.stone);
    _atWork(w, p);
    final more = w.people.step(w);
    expect(second.standing, isTrue);
    expect(t.stoneHouses, 2);
    expect(
      more.where((n) => n.event == ChronicleEvent.builtStoneHouse),
      isEmpty,
    );
  });

  test('by wood a house of stone takes no hide; its roof is poles fetched '
      'after the walls', () {
    final w = _withSite();
    final building = _mason(w, wood: true);
    final t = w.people.tribe!..hides = 0;
    final wood = Building.woodNear(w.people.mapOf(w), w.nature.forest, t.camp)!;
    final own = [
      for (final d in w.people.dwellingsAt(t.camp))
        if (d.tribe == t.id) d,
    ];
    final p = t.people.firstWhere((p) => !p.child);
    final r = WorldRandom(1);
    expect(building.send(p, r), isTrue);
    final house = _begun(w)!;
    expect(house.frame, Frame.stone);
    expect(house.poleRoof, isTrue);
    expect(t.stones, 0);
    expect(t.hides, 0);
    expect(People.stoneRoofTrips, People.hutTrips);
    // The walls: works at the camp.
    for (var k = 0; k < People.stoneTrips; k++) {
      expect(cellAt(p.tx, p.ty, w.land.size), t.camp, reason: 'wall $k');
      _cameTo(w, p, t.camp);
      expect(building.worked(p, r), isTrue);
      expect(house.standing, isFalse);
    }
    // The roof: poles fetched from the wood, the walls standing.
    for (var k = 0; k < People.stoneRoofTrips; k++) {
      expect(cellAt(p.tx, p.ty, w.land.size), wood, reason: 'roof $k');
      final done = house.done;
      _cameTo(w, p, wood);
      expect(building.arrive(p, r), isTrue);
      expect(house.done, greaterThan(done));
      if (k < People.stoneRoofTrips - 1) {
        final roofed = house.done;
        expect(house.standing, isFalse);
        expect(cellAt(p.tx, p.ty, w.land.size), t.camp);
        _cameTo(w, p, t.camp);
        expect(building.arrive(p, r), isTrue);
        expect(house.done, roofed, reason: 'no work at home');
      }
    }
    expect(house.standing, isTrue);
    expect(building.finished, [house]);
    expect(w.people.dwellings.contains(own.first), isFalse);
  });

  test('with no wood near the house of stone takes a hide, as before', () {
    final w = _withSite();
    final building = _mason(w);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((p) => !p.child);
    t.hides = People.stoneHides - 1;
    expect(building.send(p, WorldRandom(1)), isFalse);
    t.hides = People.stoneHides;
    expect(building.send(p, WorldRandom(1)), isTrue);
    final house = _begun(w)!;
    expect(house.poleRoof, isFalse);
    expect(t.hides, 0);
    for (var k = 0; k < People.stoneTrips; k++) {
      _cameTo(w, p, t.camp);
      building.worked(p, WorldRandom(1));
    }
    expect(house.standing, isTrue);
  });

  test('the wood gone under the roof, a hide roofs it, or they wait', () {
    final w = _withSite();
    final building = _mason(w, wood: true);
    final t = w.people.tribe!..hides = 0;
    final p = t.people.firstWhere((p) => !p.child);
    final r = WorldRandom(1);
    building.send(p, r);
    final house = _begun(w)!;
    for (var k = 0; k < People.stoneTrips; k++) {
      _cameTo(w, p, t.camp);
      building.worked(p, r);
    }
    final walls = house.done;
    _clearWood(w);
    // No hide: they wait, none sent.
    _atWork(w, p);
    expect(building.worked(p, r), isFalse);
    expect(building.send(p, r), isFalse);
    expect(house.done, walls);
    expect(house.poleRoof, isTrue);
    // A hide: it roofs the house, one work at the camp.
    t.hides = People.stoneHides;
    expect(building.send(p, r), isTrue);
    expect(house.poleRoof, isFalse);
    expect(t.hides, 0);
    expect(cellAt(p.tx, p.ty, w.land.size), t.camp);
    expect(house.standing, isFalse);
    _atWork(w, p);
    building.worked(p, r);
    expect(house.standing, isTrue);
    expect(building.finished, [house]);
  });

  test('a roof of poles is read back; a house written before reads as '
      'roofed with hide', () {
    Dwelling back(Map<String, Object?> json) => Dwelling.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    )!;
    final poles = Dwelling(
      cell: 5,
      tribe: 1,
      frame: Frame.stone,
      done: 5 / 6,
      builtYear: 3,
      poleRoof: true,
    );
    expect(poles.toJson()['roof'], 'poles');
    final read = back(poles.toJson());
    expect(read.poleRoof, isTrue);
    expect(read.done, 5 / 6);
    final hide = Dwelling(
      cell: 5,
      tribe: 1,
      frame: Frame.stone,
      done: .5,
      builtYear: 3,
    );
    expect(hide.toJson().containsKey('roof'), isFalse);
    expect(back(hide.toJson()).poleRoof, isFalse);
    expect(back(poles.toJson()..remove('roof')).poleRoof, isFalse);
  });

  test('a house of stone left stands for ages, a hut for years', () {
    final w = _withSite();
    final t = w.people.tribe!, now = w.year!;
    Dwelling left(Frame frame, int years) => Dwelling(
      cell: t.camp,
      tribe: t.id + 9,
      frame: frame,
      done: 1,
      builtYear: 0,
      leftYear: now - years,
    );
    final stone = left(Frame.stone, People.hutYears + 1);
    final old = left(Frame.stone, People.stoneYears);
    final hut = left(Frame.poles, People.hutYears);
    final bone = left(Frame.bones, People.hutYears - 1);
    w.people.dwellings.addAll([stone, old, hut, bone]);
    w.people.year(w, now);
    expect(w.people.dwellings.contains(stone), isTrue);
    expect(w.people.dwellings.contains(old), isFalse);
    expect(w.people.dwellings.contains(hut), isFalse);
    expect(w.people.dwellings.contains(bone), isTrue);
    expect(People.leftYears(Frame.poles), People.hutYears);
    expect(People.leftYears(Frame.bones), People.hutYears);
    expect(People.leftYears(Frame.stone), People.stoneYears);
  });

  test('a tribe come back lives in its houses of stone again', () {
    final w = _withSite();
    _quarrier(w);
    final t = w.people.tribe!..hides = 100;
    for (final d in w.people.dwellingsAt(t.camp).toList()) {
      d
        ..frame = Frame.stone
        ..leftYear = w.year! - 30;
    }
    w.people.step(w);
    final own = w.people.dwellingsAt(t.camp).toList();
    expect(own.every((d) => d.leftYear == null), isTrue);
    expect(own.every((d) => d.lived > 0), isTrue);
    expect(w.people.housed(t), 1);
    final p = t.people.firstWhere((p) => !p.child);
    _stand(w);
    expect(w.people.buildingOf(w, t).send(p, WorldRandom(1)), isFalse);
    expect(_begun(w), isNull);
  });

  test('a house of stone and the count of them are read back', () {
    final d = Dwelling.fromJson({
      'cell': 3,
      'tribe': 0,
      'frame': 'stone',
      'built': 5,
    })!;
    expect(d.frame, Frame.stone);
    final w = _withSite();
    final t = w.people.tribe!..stoneHouses = 2;
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>;
    expect(Tribe.fromJson(json).stoneHouses, 2);
    expect(Tribe.fromJson(json..remove('stoneHouses')).stoneHouses, 0);
  });
}

/// [w] with [deposit] in the ground of [cell], as the volcano lays new
/// land: its people step on it.
void _layAt(World w, int cell, Deposit? deposit) {
  final json = jsonDecode(jsonEncode(w.land.toJson())) as Map<String, Object?>;
  (json['deposit']! as List<Object?>)[cell] = deposit?.toJson();
  _reland(w, WorldLand.fromJson(json));
  _stand(w);
}

/// A step of [w] in which a grown one of its tribe at [q] breaks a load
/// of stone; the notes of the step.
List<NatureNote> _load(World w, Quarry q) {
  final t = w.people.tribe!;
  final p = t.people.firstWhere((p) => !p.child);
  final stand = _standAt(w, q), size = w.land.size;
  _put(p, stand % size + 0.5, stand ~/ size + 0.5);
  p
    ..task = Task.quarry
    ..rest = 0;
  q.work = People.quarryWork - People.quarryBout;
  final stones = t.stones;
  final notes = w.people.step(w);
  expect(t.stones, stones + People.stoneLoad, reason: 'a load broken');
  return notes;
}

/// The lines of ore found in [notes].
List<NatureNote> _found(List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == ChronicleEvent.foundOre) n,
];

/// The ores [t] knows, with the years it found them.
List<(Ore?, int)> _ores(Tribe t) => [
  for (final k in t.knowledge.entries)
    if (k.what == Knowing.ore) (k.ore, k.year),
];

void _ore() {
  test('a load from a vein finds its ore, told once', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    _layAt(w, q.cell, const Deposit(Ore.copper, DepositKind.vein));
    final found = _found(_load(w, q));
    expect(found, hasLength(1));
    expect(found.single.args, {'ore': 'copper'});
    expect(_ores(t), [(Ore.copper, w.year)]);
    _stand(w);
    expect(_found(_load(w, q)), isEmpty);
    expect(_ores(t), [(Ore.copper, w.year)]);
    expect(w.people.sent.isEmpty, isTrue, reason: 'a find is not sent');
  });

  test('an outcrop or no ore finds nothing; a vein of salt is found', () {
    final w = _withSite();
    final q = _quarrier(w);
    final t = w.people.tribe!;
    _layAt(w, q.cell, const Deposit(Ore.copper, DepositKind.outcrop));
    expect(_found(_load(w, q)), isEmpty);
    _layAt(w, q.cell, null);
    expect(_found(_load(w, q)), isEmpty);
    expect(_ores(t), isEmpty);
    _layAt(w, q.cell, const Deposit(Ore.salt, DepositKind.vein));
    expect(_found(_load(w, q)).single.args, {'ore': 'salt'});
    expect(_ores(t), [(Ore.salt, w.year)]);
  });

  test('the last load of a vein finds its ore, not the rock beside', () {
    final w = _withSite(Preset.highlands, 10);
    final q = _quarrier(w);
    final t = w.people.tribe!, from = q.cell;
    _layAt(w, from, const Deposit(Ore.tin, DepositKind.vein));
    q.taken = People.quarryDepth - People.stoneLoad;
    _load(w, q);
    expect(w.people.worked, contains(from));
    expect(_ores(t).single.$1, Ore.tin);
  });

  test('a thing found of an ore is read back; an ore not known is let go', () {
    const k = Known(Knowing.ore, ore: Ore.iron, year: 7);
    final back = Known.fromJson(
      jsonDecode(jsonEncode(k.toJson())) as Map<String, Object?>,
    )!;
    expect(back.what, Knowing.ore);
    expect(back.ore, Ore.iron);
    expect(back.year, 7);
    expect(Known.fromJson({...k.toJson(), 'ore': 'mithril'}), isNull);
    final known = Knowledge()..add(k);
    expect(known.knows(Knowing.ore, ore: Ore.iron), isTrue);
    expect(known.knows(Knowing.ore, ore: Ore.gold), isFalse);
    expect(known.knows(Knowing.ore), isFalse);
    expect(known.add(const Known(Knowing.ore, ore: Ore.gold, year: 8)), isTrue);
    expect(
      known.add(const Known(Knowing.ore, ore: Ore.iron, year: 9)),
      isFalse,
    );
  });
}

void main() {
  group('places', _places);
  group('working out', _workingOut);
  group('kept', _kept);
  group('knowing', _knowing);
  group('quarrying', _quarrying);
  group('stone house', _stoneHouse);
  group('ore', _ore);
}
