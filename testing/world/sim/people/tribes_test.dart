import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/names.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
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

/// The cells from [a] to [b] of a map [size] across, along the farther
/// axis.
int _apart(int a, int b, int size) =>
    math.max((a % size - b % size).abs(), (a ~/ size - b ~/ size).abs());

/// [w] settled; and beside its tribe a second one of six, four grown and
/// two children, at a camp by the water no nearer than [People.farMove] to
/// the first's, the cheapest of those [from] reaches: from the first's
/// camp by default.
World _twoTribes([World? w, int? from]) {
  w ??= _settled(Preset.broadleaf, 3);
  final people = w.people, first = people.tribe!;
  final m = people.mapOf(w), size = m.size;
  final camp = first.chooseCamp(
    m,
    from: from,
    drinkSteps: people.drinkOf(w).steps,
    ok: (i) => _apart(i, first.camp, size) >= People.farMove,
  )!;
  final x = camp % size + 0.5, y = camp ~/ size + 0.5;
  final second = Tribe(
    id: people.nextTribe++,
    people: [
      for (var k = 0; k < 6; k++)
        Person(
          id: people.nextId++,
          name: 'Second $k',
          female: k.isEven,
          age: k < 4 ? 20.0 + k : 8,
          life: 50,
          x: x,
          y: y,
        ),
    ],
    camp: camp,
    arrivedYear: w.year!,
    arrivedCount: 6,
  );
  people.tribes.add(second);
  return w;
}

void main() {
  test('an old save reads one tribe with a name and its wait', () {
    final w = _settled(Preset.broadleaf, 3);
    final json =
        jsonDecode(jsonEncode(w.people.toJson())) as Map<String, Object?>;
    final tribe =
        (json.remove('tribes')! as List<Object?>).single!
            as Map<String, Object?>;
    json.remove('nextTribe');
    for (final key in ['id', 'name', 'lastSplit', 'mustRest']) {
      tribe.remove(key);
    }
    json
      ..['tribe'] = tribe
      ..['mustRest'] = 5;
    final read = People.fromJson(
      json,
      w.seed,
      cells: w.land.size * w.land.size,
    );
    final comings = read.comings;
    expect(read.tribes, hasLength(1));
    expect(read.tribe!.id, comings - 1);
    expect(read.tribe!.name, tribeName(comings - 1));
    expect(read.tribe!.mustRest, 5);
    expect(read.nextTribe, comings);
  });

  test('two tribes live side by side', () {
    final w = _twoTribes();
    final drawn = w.people.random.state;
    for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
      _step(w);
    }
    expect(w.people.tribes, hasLength(2));
    expect(w.people.tribes.every((t) => t.people.isNotEmpty), isTrue);
    expect(w.people.random.state, isNot(drawn));
    final back = _copy(w);
    expect(back.people.tribes, hasLength(2));
    for (var k = 0; k < 200; k++) {
      _step(w);
      _step(back);
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });

  test('a tribe that dies goes alone', () {
    final w = _twoTribes();
    final first = w.people.tribes.first.id;
    w.people.tribes.last.people.clear();
    final notes = w.people.step(w);
    expect(w.people.tribes, hasLength(1));
    expect(w.people.tribes.single.id, first);
    expect(
      notes.where((n) => n.event == ChronicleEvent.tribeDied),
      hasLength(1),
    );
    expect(w.people.canBring, isFalse);
  });

  test('a tribe that dies keeps its name from the tribes after it', () {
    final w = _twoTribes();
    final people = w.people;
    // The second tribe bears the name the next one would be given.
    final name = tribeName(people.nextTribe);
    final second = people.tribes.last;
    people.tribes.last = Tribe(
      id: second.id,
      name: name,
      people: second.people,
      camp: second.camp,
      arrivedYear: second.arrivedYear,
      arrivedCount: second.arrivedCount,
    );
    expect(people.nextName(), isNot(name), reason: 'a living name');
    people.tribes.last.people.clear();
    people.step(w);
    expect(people.tribes.map((t) => t.name), isNot(contains(name)));
    expect(people.gone, {name});
    expect(people.nextName(), isNot(name), reason: 'a dead name');
    final back = People.fromJson(
      jsonDecode(jsonEncode(people.toJson())) as Map<String, Object?>,
      w.seed,
      cells: w.land.size * w.land.size,
    );
    expect(back.gone, {name});
    expect(back.nextName(), people.nextName());
  });

  test('eight tribes keep the ways to their camps over a year', () {
    final w = _settled(Preset.broadleaf, 3);
    final people = w.people, first = people.tribe!;
    final m = people.mapOf(w), size = m.size;
    final camps = [first.camp];
    while (camps.length < People.tribesMost) {
      camps.add(
        first.chooseCamp(
          m,
          from: camps.last,
          drinkSteps: people.drinkOf(w).steps,
          ok: (i) => camps.every((c) => _apart(i, c, size) >= People.farMove),
        )!,
      );
    }
    for (final camp in camps.skip(1)) {
      final x = camp % size + 0.5, y = camp ~/ size + 0.5;
      people.tribes.add(
        Tribe(
          id: people.nextTribe++,
          people: [
            for (var k = 0; k < 12; k++)
              Person(
                id: people.nextId++,
                name: 'T$camp-$k',
                female: k.isEven,
                age: k % 4 == 3 ? 8 : 20.0 + k,
                life: 70,
                x: x,
                y: y,
              ),
          ],
          camp: camp,
          arrivedYear: w.year!,
          arrivedCount: 12,
        ),
      );
    }
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      _step(w);
    }
    final before = m.waysCounted;
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      _step(w);
    }
    expect(identical(people.mapOf(w), m), isTrue);
    // 2 with the maps kept now; 16 when eight were kept, the tribes
    // pushing each other's camp maps out.
    expect(m.waysCounted - before, lessThanOrEqualTo(4));
  });

  test('the land changed under one of two tribes', () {
    // Lakeland, seed 1: a cell [x] of the first tribe's piece of land
    // with land of another piece within two cells across the water; the
    // second tribe camps on that other piece.
    final base = _settled(Preset.lakeland, 1);
    final m0 = base.people.mapOf(base), size = m0.size, id = m0.pieces.id;
    final firstCamp = base.people.tribe!.camp, home = id[firstCamp];
    final standing = {
      for (final q in base.people.tribe!.people)
        q.y.floor() * size + q.x.floor(),
    };
    Set<int> piecesNear(PeopleMap m, int x) => {
      for (var j = x ~/ size - 2; j <= x ~/ size + 2; j++)
        for (var i = x % size - 2; i <= x % size + 2; i++)
          if (i >= 0 && j >= 0 && i < size && j < size)
            if (j * size + i != x && m.walk[j * size + i])
              m.pieces.id[j * size + i],
    };
    final x = [
      for (var c = 0; c < id.length; c++)
        if (m0.walk[c] &&
            id[c] == home &&
            c != firstCamp &&
            !standing.contains(c) &&
            piecesNear(m0, c).length > 1)
          c,
    ].first;
    final other = piecesNear(m0, x).firstWhere((b) => b != home);
    final w = _twoTribes(base, id.indexOf(other));
    final first = w.people.tribes.first, second = w.people.tribes.last;
    final land = w.land.changed(water: {x: Water.lake});
    final nature = w.nature.reland(land);
    final m = PeopleMap(land, nature.map);
    // The two camps stand on two pieces, and one standing on [x] finds
    // land of both within two: only its own camp tells it where to stand.
    expect(m.walk[x], isFalse);
    expect(m.pieces.id[first.camp], isNot(m.pieces.id[second.camp]));
    expect(
      piecesNear(m, x),
      containsAll([m.pieces.id[first.camp], m.pieces.id[second.camp]]),
    );
    final p = second.people.first
      ..x = x % size + 0.5
      ..y = x ~/ size + 0.5
      ..px = x % size + 0.5
      ..py = x ~/ size + 0.5
      ..tx = x % size + 0.5
      ..ty = x ~/ size + 0.5;
    final before = [for (final q in first.people) (q.x, q.y)];
    final notes = w.people.reland(
      land,
      nature,
      w.nature.map,
      presetCold: w.conditions.preset.cold,
    );
    expect(notes, isEmpty);
    expect(second.people, contains(p));
    final at = p.y.floor() * size + p.x.floor();
    expect(m.walk[at], isTrue);
    expect(m.pieces.id[at], m.pieces.id[second.camp]);
    expect([for (final q in first.people) (q.x, q.y)], before);
  });

  test('a tribe does not camp by another', () {
    // The cheapest camp for the second tribe lies four cells from the
    // first's; the next, past [People.farMove] from it. The land round the
    // second's own camp feeds it no more, and only these two have food.
    final w = _twoTribes();
    final people = w.people..fog = null;
    final first = people.tribes.first, second = people.tribes.last;
    final m = people.mapOf(w), size = m.size, ways = m.waysTo(second.camp);
    final all = <int>[];
    second.chooseCamp(
      m,
      away: Tribe.foodRound + 1,
      drinkSteps: people.drinkOf(w).steps,
      ok: (i) {
        all.add(i);
        return false;
      },
    );
    final near = all.firstWhere((i) => _apart(i, first.camp, size) == 4);
    final far = all.firstWhere(
      (i) =>
          _apart(i, first.camp, size) >= People.farMove + Tribe.foodRound &&
          ways[i] >= ways[near] + 2 * Tribe.foodRound + 1,
    );
    final food = people.foodOf(w)!;
    for (var i = 0; i < size * size; i++) {
      if (_apart(i, second.camp, size) > Tribe.foodRound &&
          (_apart(i, near, size) <= Tribe.foodRound ||
              _apart(i, far, size) <= Tribe.foodRound)) {
        continue;
      }
      for (final f in Food.values) {
        if (f.stocked) food.take(f, i, double.infinity);
      }
    }
    first
      ..moveRest = Nature.secondsPerYear * 100
      ..mustRest = Nature.secondsPerYear * 100;
    int? to;
    people.onMove = (from, goal, _, _) {
      if (from == second.camp) to = goal;
    };
    for (var k = 0; k < 3 && to == null; k++) {
      people.step(w);
    }
    expect(to, isNotNull);
    expect(_apart(to!, first.camp, size), greaterThanOrEqualTo(People.farMove));
  });

  test('a tribe that must move camps by another where no place is apart', () {
    // The lava glows over every cell [People.farMove] or more from the
    // first tribe, the second's camp among them: it must move, and by
    // stages, apart from the first, no camp is safe. It goes near the first.
    final base = _twoTribes();
    final size = base.land.size;
    final first = base.people.tribes.first, second = base.people.tribes.last;
    final json = base.toJson();
    final volcano = (json['nature']! as Map<String, Object?>)['volcano'] =
        <String, Object?>{
          'heat': [
            for (var i = 0; i < size * size; i++)
              if (_apart(i, first.camp, size) >= People.farMove) ...[
                i,
                Nature.secondsPerYear * 100,
              ],
          ],
        };
    expect(volcano, isNotEmpty);
    final w = World.fromJson(json);
    final people = w.people;
    people.tribes.first
      ..moveRest = Nature.secondsPerYear * 100
      ..mustRest = Nature.secondsPerYear * 100;
    int? to;
    people.onMove = (from, goal, _, _) {
      if (from == second.camp) to = goal;
    };
    for (var k = 0; k < 3 && to == null; k++) {
      people.step(w);
    }
    expect(to, isNotNull);
    expect(_apart(to!, first.camp, size), lessThan(People.farMove));
  });
}
