import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/fog.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/walking.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _size = 24;

/// A meadow [_size] across at height 1 with [water], [heights] and the
/// cells [outside] the map laid on it.
WorldLand _land({
  Map<int, Water> water = const {},
  Map<int, int> heights = const {},
  Set<int> outside = const {},
}) {
  const n = _size * _size;
  return WorldLand(
    size: _size,
    inside: [for (var i = 0; i < n; i++) !outside.contains(i)],
    height: [for (var i = 0; i < n; i++) heights[i] ?? 1],
    ground: List.filled(n, Ground.meadow),
    water: [for (var i = 0; i < n; i++) water[i] ?? Water.none],
    snow: List.filled(n, false),
    timber: List.filled(n, 0),
    fruit: List.filled(n, 0),
    grassMax: List.filled(n, 1),
    tree: List.filled(n, null),
    deposit: List.filled(n, null),
    riseOrder: const [],
    waterOrder: const [],
    greenStart: List.filled(n, 0),
  );
}

int _at(int x, int y) => y * _size + x;

/// The cells within [r] of ([x], [y]) along both axes, on the map.
Set<int> _square(int x, int y, int r) => {
  for (var j = y - r; j <= y + r; j++)
    for (var i = x - r; i <= x + r; i++)
      if (i >= 0 && j >= 0 && i < _size && j < _size) _at(i, j),
};

World _living(int seed, {People? people}) {
  final w = World.create(StartConditions.of(Preset.broadleaf), seed);
  if (people != null) w.people = people;
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return w;
}

/// The broadleaf world of [seed] stepped to the tick its people came on.
World _arrived(int seed) {
  final w = _living(seed);
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  return w;
}

/// A world of [seed] whose people never come, stepped to tick [tick].
World _without(int seed, int tick) {
  final w = _living(seed, people: People.start(seed, never: true));
  while (w.tick < tick) {
    w.step();
  }
  return w;
}

void _onSteps(World w, int steps) {
  for (var k = 0; k < steps * Nature.ticksPerStep; k++) {
    w.step();
  }
}

Set<int> _seenOf(Fog f) => {
  for (var i = 0; i < f.seen.length; i++)
    if (f.seen[i] != 0) i,
};

void main() {
  test('fog falls when the people come, not before', () {
    final w = _living(1);
    while (w.people.tribe == null) {
      expect(w.people.fog, isNull, reason: 'tick ${w.tick}');
      w.step();
      expect(w.year!, lessThanOrEqualTo(People.arriveYear + 1));
    }
    final fog = w.people.fog;
    expect(fog, isNotNull);
    final again = Fog.covered(w.land.size * w.land.size);
    for (final p in w.people.tribe!.people) {
      again.look(w.land, p.x, p.y);
    }
    expect(_seenOf(fog!), isNotEmpty);
    expect(_seenOf(fog), _seenOf(again));
    expect(_seenOf(fog).length, lessThan(w.land.size * w.land.size ~/ 4));
  });

  test('a hill sees farther, and sight crosses water', () {
    final land = _land(
      heights: {_at(12, 12): 3},
      water: {
        for (var y = 0; y < _size; y++) _at(2, y): Water.lake,
        for (var y = 0; y < _size; y++) _at(3, y): Water.lake,
      },
      outside: {_at(14, 12)},
    );
    final fog = Fog.covered(_size * _size);
    final first = fog.look(land, 12.5, 12.5);
    expect(_seenOf(fog), _square(12, 12, 6)..remove(_at(14, 12)));
    expect(first.toSet(), _seenOf(fog));
    expect(first, hasLength(_seenOf(fog).length));
    expect(fog.look(land, 12.5, 12.5), isEmpty);

    // On the flat, four cells; the shore beyond a strait of two is seen.
    final flat = Fog.covered(_size * _size)..look(land, 1.5, 12.5);
    expect(flat.isSeen(_at(5, 12)), isTrue);
    expect(flat.isSeen(_at(6, 12)), isFalse);
    expect(flat.isSeen(_at(4, 8)), isTrue);
    expect(flat.isSeen(_at(4, 7)), isFalse);
    expect(flat.isSeen(_at(3, 12)), isTrue);
  });

  test('what is seen stays seen, through the tribe dying and the disk', () {
    final w = _arrived(1);
    _onSteps(w, 40);
    final fog = w.people.fog!;
    final before = _seenOf(fog);
    expect(before, isNotEmpty);

    final back = Fog.fromJson(
      jsonDecode(jsonEncode(fog.toJson())) as String,
      w.land.size * w.land.size,
    );
    expect(_seenOf(back), before);

    w.people.tribe!.people.clear();
    _onSteps(w, 5);
    expect(w.people.tribe, isNull);
    expect(w.people.fog, same(fog));
    expect(_seenOf(fog), before);

    final copy = World.fromJson(
      jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>,
    );
    expect(_seenOf(copy.people.fog!), before);
    _onSteps(w, 3);
    expect(_seenOf(w.people.fog!), before);
  });

  test('unreadable fog of people who came is all covered, not an error', () {
    final w = _arrived(1);
    final cells = w.land.size * w.land.size;
    for (final bad in <Object?>[null, 'not base64 !!', 'AAAA', 7]) {
      final json =
          jsonDecode(jsonEncode(w.people.toJson())) as Map<String, Object?>;
      if (bad == null) {
        json.remove('fog');
      } else {
        json['fog'] = bad;
      }
      final people = People.fromJson(json, 1, cells: cells);
      expect(people.fog, isNotNull, reason: '$bad');
      expect(_seenOf(people.fog!), isEmpty, reason: '$bad');
    }
  });

  test('the tribe picks a camp only among seen land, and a scout goes to '
      'the closed', () {
    final water = {
      for (var y = 10; y <= 12; y++) _at(2, y): Water.lake,
      for (var y = 10; y <= 12; y++) _at(21, y): Water.lake,
    };
    final land = _land(water: water);
    final m = PeopleMap(land, NatureMap(land));
    final adults = [
      for (var k = 0; k < 4; k++)
        Person(
          id: k,
          name: 'P$k',
          female: k.isEven,
          age: 25,
          life: 50,
          x: 4.5,
          y: 11.5,
          rest: 0.01,
        ),
    ];
    final t = Tribe(
      people: adults,
      camp: _at(4, 11),
      arrivedYear: 20,
      arrivedCount: 4,
    );
    // Unfogged, the near lake is chosen.
    expect(t.chooseCamp(m)! % _size, lessThan(8));

    // Only the far end is seen: the camp is chosen there.
    final far = Fog.covered(_size * _size);
    for (final i in _square(21, 11, 6)) {
      far.seen[i] = 1;
    }
    final camp = t.chooseCamp(m, seen: far.isSeen)!;
    expect(far.isSeen(camp), isTrue);
    expect(camp % _size, greaterThan(14));

    // Only the near end is seen, and no other water: a scout goes to the
    // nearest closed cell and comes back, seeing on the way.
    final fog = Fog.covered(_size * _size);
    for (var y = 0; y < _size; y++) {
      for (var x = 0; x <= 8; x++) {
        fog.seen[_at(x, y)] = 1;
      }
    }
    final r = WorldRandom(5);
    final dt = Nature.stepSeconds;
    walkPeople(t, m, dt, r, fog: fog);
    final scouts = [
      for (final p in adults)
        if (p.task == Task.scout) p,
    ];
    expect(scouts, isNotEmpty);
    expect(scouts.length, lessThanOrEqualTo(2));
    for (final p in scouts) {
      expect(p.tx.floor(), 9);
      expect(p.ty.floor(), 11);
    }
    final out = scouts.length;
    for (var k = 0; k < 4000; k++) {
      for (final p in adults) {
        fog.look(land, p.x, p.y);
      }
      walkPeople(t, m, dt, r, fog: fog);
      if (fog.isSeen(_at(9, 11)) && scouts.every((p) => p.task != Task.scout)) {
        break;
      }
    }
    expect(fog.isSeen(_at(9, 11)), isTrue);
    expect(out, greaterThan(0));
    for (final p in scouts) {
      expect(p.task, isNot(Task.scout));
    }
    // Every goal of a gatherer was seen land.
    for (var k = 0; k < 2000; k++) {
      walkPeople(t, m, dt, r, fog: fog);
      for (final p in adults) {
        if (p.task == Task.gather) {
          expect(fog.isSeen(_at(p.tx.floor(), p.ty.floor())), isTrue);
        }
      }
    }
  });

  test('no scout goes while the seen land has other water and is mostly '
      'seen; one goes when it is not mostly seen', () {
    final water = {
      for (var y = 10; y <= 12; y++) _at(2, y): Water.lake,
      for (var y = 10; y <= 12; y++) _at(21, y): Water.lake,
    };
    final land = _land(water: water);
    final m = PeopleMap(land, NatureMap(land));
    List<Person> adults() => [
      for (var k = 0; k < 4; k++)
        Person(
          id: k,
          name: 'P$k',
          female: k.isEven,
          age: 25,
          life: 50,
          x: 4.5,
          y: 11.5,
          rest: 0.01,
        ),
    ];
    bool scouted(int nearTo) {
      final fog = Fog.covered(_size * _size);
      for (final i in _square(21, 11, 4)) {
        fog.seen[i] = 1;
      }
      for (var y = 0; y < _size; y++) {
        for (var x = 0; x <= nearTo; x++) {
          fog.seen[_at(x, y)] = 1;
        }
      }
      final people = adults();
      final t = Tribe(
        people: people,
        camp: _at(4, 11),
        arrivedYear: 20,
        arrivedCount: 4,
      );
      walkPeople(t, m, Nature.stepSeconds, WorldRandom(5), fog: fog);
      return people.any((p) => p.task == Task.scout);
    }

    expect(scouted(5), isTrue);
    expect(scouted(8), isFalse);
  });

  test('a tribe long without a scout out sends one to look, need or not', () {
    final water = {
      for (var y = 10; y <= 12; y++) _at(2, y): Water.lake,
      for (var y = 10; y <= 12; y++) _at(21, y): Water.lake,
    };
    final land = _land(water: water);
    final m = PeopleMap(land, NatureMap(land));

    /// The tribe of four at a camp whose land is mostly seen and has other
    /// water, [since] seconds since a scout last went, after a step.
    Tribe walked(double since) {
      final fog = Fog.covered(_size * _size);
      for (final i in _square(21, 11, 4)) {
        fog.seen[i] = 1;
      }
      for (var y = 0; y < _size; y++) {
        for (var x = 0; x <= 8; x++) {
          fog.seen[_at(x, y)] = 1;
        }
      }
      final t = Tribe(
        people: [
          for (var k = 0; k < 4; k++)
            Person(
              id: k,
              name: 'P$k',
              female: k.isEven,
              age: 25,
              life: 50,
              x: 4.5,
              y: 11.5,
              rest: 0.01,
            ),
        ],
        camp: _at(4, 11),
        arrivedYear: 20,
        arrivedCount: 4,
        sinceScout: since,
      );
      walkPeople(t, m, Nature.stepSeconds, WorldRandom(5), fog: fog);
      return t;
    }

    bool scouting(Tribe t) => t.people.any((p) => p.task == Task.scout);
    // No need: none goes yet, and the time without a scout grows.
    final early = walked(Tribe.curiousAfter - 1);
    expect(scouting(early), isFalse);
    expect(early.sinceScout, Tribe.curiousAfter - 1 + Nature.stepSeconds);
    // Long enough without one: a scout goes to look, and the count is new.
    final late = walked(Tribe.curiousAfter);
    expect(scouting(late), isTrue);
    expect(late.sinceScout, 0);
    // The count is kept with the tribe.
    final back = Tribe.fromJson(
      jsonDecode(jsonEncode(early.toJson())) as Map<String, Object?>,
    );
    expect(back.sinceScout, early.sinceScout);
  });

  test("nature's chronicle goes on under the fog", () {
    final a = _arrived(1);
    final b = _without(1, a.tick);
    expect(a.people.fog, isNotNull);
    expect(b.people.fog, isNull);
    expect(b.tick, a.tick);
    for (final w in [a, b]) {
      w.lightFire();
      expect(w.nature.fire.burning, isTrue);
    }
    for (
      var k = 0;
      k < 4000 && (a.nature.fire.burning || b.nature.fire.burning);
      k++
    ) {
      _onSteps(a, 1);
      _onSteps(b, 1);
    }
    List<String> fires(World w) => [
      for (final e in w.chronicle.entries)
        if (e.event == ChronicleEvent.forestFire) '${e.tick} ${e.args}',
    ];
    expect(fires(a), isNotEmpty);
    expect(fires(a), fires(b));
    expect(_seenOf(a.people.fog!).length, lessThan(a.land.size * a.land.size));
  });

  test('newly seen cells are revised once a step, and walking alone '
      'revises nothing', () {
    final w = _arrived(1);
    var grew = 0, walked = 0;
    for (var k = 0; k < 240; k++) {
      final year = w.year;
      final before = w.revision;
      final seen = _seenOf(w.people.fog!);
      final at = [for (final p in w.people.tribe!.people) (p.x, p.y)];
      _onSteps(w, 1);
      if (w.year != year || w.nature.fire.burning) continue;
      final fresh = _seenOf(w.people.fog!).difference(seen);
      if (fresh.isEmpty) {
        expect(w.revision, before, reason: 'step $k');
        final now = [for (final p in w.people.tribe!.people) (p.x, p.y)];
        if (now.length == at.length &&
            Iterable.generate(at.length).any((i) => now[i] != at[i])) {
          walked++;
        }
      } else {
        grew++;
        expect(w.revision, before + 1, reason: 'step $k');
        expect(w.changedSince(before)!.toSet(), fresh, reason: 'step $k');
      }
    }
    expect(grew, greaterThan(0));
    expect(walked, greaterThan(0));
  });
}
