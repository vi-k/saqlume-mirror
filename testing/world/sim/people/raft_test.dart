import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/ferry.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/splitting.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/well.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _size = 20;

/// A meadow [_size] across at height 1, with [water] and [heights] laid on
/// it by cell.
WorldLand _land({
  Map<int, Water> water = const {},
  Map<int, int> heights = const {},
}) {
  const n = _size * _size;
  return WorldLand(
    size: _size,
    inside: List.filled(n, true),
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

PeopleMap _mapOf(WorldLand land) => PeopleMap(land, NatureMap(land));

/// Every row of [what] in the columns [from] to [to], laid on a meadow.
Map<int, Water> _columns(int from, int to, Water what) => {
  for (var x = from; x <= to; x++)
    for (var y = 0; y < _size; y++) _at(x, y): what,
};

/// A map whose columns [from] to [to] are [what], the rest meadow.
PeopleMap _strait(int from, int to, [Water what = Water.sea]) =>
    _mapOf(_land(water: _columns(from, to, what)));

/// The shores of [m] on row [y].
List<Shore> _row(PeopleMap m, int y) => [
  for (final s in m.shores)
    if (s.near ~/ _size == y) s,
];

void _shores() {
  test('a strait of one or two cells gives shores both ways', () {
    for (final to in [9, 10]) {
      final m = _strait(9, to);
      expect(_row(m, 5), [
        (near: _at(8, 5), far: _at(to + 1, 5)),
        (near: _at(to + 1, 5), far: _at(8, 5)),
      ], reason: 'water to column $to');
      expect(m.shores, hasLength(2 * _size));
    }
  });

  test('shores go by ascending near, then far', () {
    final m = _strait(9, 9);
    for (var i = 1; i < m.shores.length; i++) {
      final a = m.shores[i - 1], b = m.shores[i];
      expect(
        a.near < b.near || (a.near == b.near && a.far < b.far),
        isTrue,
        reason: '$a before $b',
      );
    }
  });

  test('three cells of water are too wide', () {
    expect(_strait(9, 11).shores, isEmpty);
  });

  test('a river and a lake are crossed as the sea is', () {
    expect(_strait(9, 10, Water.lake).shores, isNotEmpty);
    // A river of two cells has fords only where a bank is one cell away.
    expect(_strait(9, 10, Water.river).shores, hasLength(2 * _size));
  });

  test('a mountain, a spring or land between is no strait', () {
    final mountain = _mapOf(
      _land(
        water: _columns(9, 9, Water.sea),
        heights: {
          for (var y = 0; y < _size; y++) _at(10, y): WorldLand.mountainFrom,
        },
      ),
    );
    expect(_row(mountain, 5), isEmpty);
    final spring = _mapOf(
      _land(
        water: {
          ..._columns(9, 9, Water.sea),
          ..._columns(10, 10, Water.spring),
        },
      ),
    );
    expect(_row(spring, 5), isEmpty);
    // A one-cell isle: the shores are to it, not past it.
    final isle = _mapOf(
      _land(
        water: {..._columns(8, 8, Water.sea), ..._columns(10, 10, Water.sea)},
      ),
    );
    expect(
      [for (final s in _row(isle, 5)) (s.near % _size, s.far % _size)],
      [(7, 9), (9, 7), (9, 11), (11, 9)],
    );
  });

  test('banks a ford joins have no shores between them', () {
    final m = _strait(10, 10, Water.river);
    expect(m.fords.where((f) => f), isNotEmpty);
    expect(m.pieces.cells, hasLength(1));
    expect(m.shores, isEmpty);
  });

  test('the landings across from a cell', () {
    final m = _strait(9, 9);
    expect(m.farFrom(_at(8, 5)), [_at(10, 5)]);
    expect(m.farFrom(_at(3, 5)), isEmpty);
  });
}

/// The first (preset, seed) with a tribe whose camp piece faces another.
(Preset, int)? _found;

/// The world of seed [seed] of [preset] stepped to the tick its people
/// came on, the tribe standing at its camp.
World _arrived(Preset preset, int seed) {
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

/// The shores of [w]'s camp piece: near on it, far on another.
List<Shore> _homeShores(World w) {
  final t = w.people.tribe;
  if (t == null) return const [];
  final m = w.people.mapOf(w), home = m.pieces.id[t.camp];
  return [
    for (final s in m.shores)
      if (m.pieces.id[s.near] == home) s,
  ];
}

/// A world with a tribe whose camp piece faces another land.
World _faced() {
  if (_found case (final preset, final seed)?) return _arrived(preset, seed);
  for (final preset in [Preset.archipelago, Preset.delta, Preset.lakeland]) {
    for (var seed = 1; seed <= 8; seed++) {
      final w = _arrived(preset, seed);
      if (_homeShores(w).isNotEmpty) {
        _found = (preset, seed);
        return w;
      }
    }
  }
  throw StateError('no world whose camp faces another land');
}

/// The tribe of [w] at its camp, none moving, all well and fed.
void _stand(World w) {
  final t = w.people.tribe;
  if (t == null) return;
  t
    ..moving = false
    ..route.clear()
    ..moveRest = 1e9;
  for (final q in t.people) {
    _put(q, t.camp % _size0(w) + 0.5, t.camp ~/ _size0(w) + 0.5);
  }
}

int _size0(World w) => w.land.size;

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

/// The first [n] grown of [w]'s tribe stand at [cell], the rest at the
/// camp; with [children] the children stand at [cell] too.
void _standAt(World w, int cell, {int n = 1, bool children = false}) {
  _stand(w);
  final size = _size0(w);
  var k = 0;
  for (final q in w.people.tribe!.people) {
    if (q.child ? !children : k++ >= n) continue;
    _put(q, cell % size + 0.5, cell ~/ size + 0.5);
  }
}

/// Fells every tree and dead trunk within [People.raftWood] of [cell].
void _bare(World w, int cell) {
  final f = w.nature.forest, size = _size0(w);
  for (var dy = -People.raftWood; dy <= People.raftWood; dy++) {
    for (var dx = -People.raftWood; dx <= People.raftWood; dx++) {
      final x = cell % size + dx, y = cell ~/ size + dy;
      if (x < 0 || y < 0 || x >= size || y >= size) continue;
      f.tree[y * size + x] = null;
      f.dead[y * size + x] = 0;
    }
  }
}

/// A dead trunk on [cell].
void _trunk(World w, int cell) => w.nature.forest.dead[cell] = 5;

/// A walked cell within [People.raftWood] of [cell], not [cell].
int _wooded(World w, int cell) {
  final m = w.people.mapOf(w), size = _size0(w);
  for (final d in [1, -1, size, -size, size + 1, -size - 1, 2, -2]) {
    final i = cell + d;
    if (i >= 0 && i < m.walk.length && m.walk[i]) {
      final dx = (i % size - cell % size).abs();
      if (dx <= People.raftWood) return i;
    }
  }
  throw StateError('no walked cell by $cell');
}

/// Makes [far] seen, or not.
void _see(World w, int far, {bool seen = true}) =>
    w.people.fog!.seen[far] = seen ? 1 : 0;

/// A landing of the camp's piece facing a landing of another, with wood by
/// it and the other seen, [n] grown ones standing on it.
({World w, Shore s}) _ready({int n = 1}) {
  final w = _faced();
  final s = _homeShores(w).first;
  _bare(w, s.near);
  _trunk(w, _wooded(w, s.near));
  _see(w, s.far);
  _standAt(w, s.near, n: n);
  return (w: w, s: s);
}

List<NatureNote> _learnt(List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == ChronicleEvent.learnedRaft) n,
];

/// The seconds of need [r]'s tribe gained in one step.
double _gained(({World w, Shore s}) r) {
  final t = r.w.people.tribe!, before = t.raftTime;
  r.w.people.step(r.w);
  return t.raftTime - before;
}

void _needs() {
  test('a grown one on a good shore adds the step to the need', () {
    expect(_gained(_ready()), closeTo(Nature.stepSeconds, 1e-9));
  });

  test('two grown ones add twice', () {
    final r = _ready(n: 2);
    expect(
      r.w.people.tribe!.people.where((p) => !p.child).length,
      greaterThan(1),
    );
    expect(_gained(r), closeTo(2 * Nature.stepSeconds, 1e-9));
  });

  test('no need of a child', () {
    final r = _ready();
    final t = r.w.people.tribe!;
    // One person, made a child, stands on the shore alone.
    for (final q in t.people) {
      q.age = 1;
      _put(q, r.s.near % _size0(r.w) + 0.5, r.s.near ~/ _size0(r.w) + 0.5);
    }
    expect(_gained(r), 0);
  });

  test('no need while moving or on a route', () {
    var r = _ready();
    var t = r.w.people.tribe!..moving = true;
    for (final q in t.people) {
      q
        ..task = Task.move
        ..tx = t.camp % _size0(r.w) + 0.5
        ..ty = t.camp ~/ _size0(r.w) + 0.5;
    }
    expect(_gained(r), 0, reason: 'moving');
    expect(t.moving, isTrue);
    r = _ready();
    t = r.w.people.tribe!..route.add(t.camp);
    expect(_gained(r), 0, reason: 'on a route');
  });

  test('no need with the far shore under fog or no wood by the near', () {
    var r = _ready();
    _see(r.w, r.s.far, seen: false);
    expect(_gained(r), 0, reason: 'fog');
    r = _ready();
    _bare(r.w, r.s.near);
    expect(_gained(r), 0, reason: 'no wood');
  });

  test('no need from the far shore, or facing the camp piece', () {
    final r = _ready();
    _standAt(r.w, r.s.far);
    expect(_gained(r), 0, reason: 'standing across the strait');
    final w = _faced(), m = w.people.mapOf(w);
    final home = m.pieces.id[w.people.tribe!.camp];
    final s = m.shores.firstWhere((s) => m.pieces.id[s.far] == home);
    _bare(w, s.near);
    _trunk(w, _wooded(w, s.near));
    _see(w, s.far);
    _standAt(w, s.near);
    final t = w.people.tribe!;
    w.people.step(w);
    expect(t.raftTime, 0, reason: 'near off the camp piece, far on it');
  });

  test('woodBy: the nearest by the larger distance, the first of equals', () {
    final w = _faced(), m = w.people.mapOf(w), f = w.nature.forest;
    final n = m.size;
    final near = _homeShores(w).first.near;
    _bare(w, near);
    expect(People.woodBy(m, f, near), isNull);
    int dist(int c) {
      final dx = (c % n - near % n).abs();
      final dy = (c ~/ n - near ~/ n).abs();
      return dx > dy ? dx : dy;
    }

    final around = [
      for (var d = -2 * n - 2; d <= 2 * n + 2; d++)
        if (d != 0 &&
            near + d >= 0 &&
            near + d < m.walk.length &&
            m.walk[near + d] &&
            dist(near + d) <= People.raftWood)
          near + d,
    ];
    expect(around.length, greaterThan(2));
    final far = around.firstWhere((c) => dist(c) == 2);
    _trunk(w, far);
    expect(People.woodBy(m, f, near), far, reason: 'dead wood two off');
    final close = around.lastWhere((c) => dist(c) == 1);
    final first = around.firstWhere((c) => dist(c) == 1);
    f.tree[close] = null;
    _trunk(w, close);
    _trunk(w, first);
    expect(People.woodBy(m, f, near), first, reason: 'nearer, first of equals');
    // Wood on a cell people do not walk is no wood.
    _bare(w, near);
    final wet = [
      for (var i = 0; i < m.walk.length; i++)
        if (!m.walk[i] && dist(i) <= 2 && i ~/ n == near ~/ n) i,
    ];
    if (wet.isNotEmpty) {
      _trunk(w, wet.first);
      expect(People.woodBy(m, f, near), isNull);
    }
  });
}

void _knows() {
  test('the need with stone takes up a first raft and gives no knowing', () {
    final r = _rafters(raft: false), w = r.w, t = w.people.tribe!;
    final bare = _ready(), u = bare.w.people.tribe!..raftTime = People.raftNeed;
    bare.w.people.step(bare.w);
    expect(u.raftAt, isNull, reason: 'no stone');
    expect(bare.w.people.crossings, isEmpty);
    t.raftTime = People.raftNeed;
    final site = w.people.raftSite(w, t)!;
    expect(_learnt(w.people.step(w)), isEmpty);
    expect(t.knowsRaft, isFalse);
    expect(t.raftTime, 0);
    expect(t.raftAt, site.near);
    final c = w.people.crossingAt(site.near)!;
    expect([c.far, c.tribe, c.ready, c.work], [site.far, t.id, false, 0]);
  });

  test('a first raft taken up and then let go gives no knowing', () {
    final r = _rafters(raft: false), w = r.w, t = w.people.tribe!;
    t.raftTime = People.raftNeed;
    w.people.step(w);
    final c = w.people.crossingAt(t.raftAt!)!;
    // The land joins its landings: the attempt is dropped.
    _cross(w, (near: c.far, far: c.near));
    final notes = w.people.step(w);
    expect(t.raftAt, isNull);
    expect(t.knowsRaft, isFalse);
    expect(_learnt(notes), isEmpty);
    expect(_tied(notes), isEmpty);
  });

  test('the first raft ready teaches the tribe, once, without tiedRaft', () {
    final r = _rafters(raft: false), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: People.raftTrips - 1);
    t.raftAt = c.near;
    final p = _grown(w).first, size = w.land.size;
    _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
    p
      ..task = Task.raft
      ..rest = 0;
    final notes = w.people.step(w);
    expect(c.ready, isTrue);
    expect(t.knowsRaft, isTrue);
    expect(_learnt(notes), hasLength(1));
    expect(_tied(notes), isEmpty);
    expect(t.knowledge.entries.where((k) => k.what == Knowing.raft), [
      isA<Known>().having((k) => k.year, 'year', w.year),
    ]);
    // A second raft is a tied one, and teaches nothing again.
    c
      ..ready = false
      ..work = People.raftTrips - 1;
    w.people.crossingsChanged();
    t.raftAt = c.near;
    _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
    p
      ..task = Task.raft
      ..rest = 0;
    final next = w.people.step(w);
    expect(_learnt(next), isEmpty);
    expect(_tied(next), hasLength(1));
  });

  test('a first attempt left by a camp moved off is taken up again, same '
      'ferry', () {
    final r = _rafters(raft: false), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: 2);
    t.raftAt = c.near;
    final m = w.people.mapOf(w), ways = m.waysTo(c.near);
    final away = [
      for (var i = 0; i < m.walk.length; i++)
        if (m.walk[i] &&
            m.pieces.id[i] == m.pieces.id[c.near] &&
            ways[i] > Feeding.reach &&
            ways[i] < NatureMap.unreached)
          i,
    ];
    expect(away, isNotEmpty);
    for (final h in _homeShores(w)) {
      if (h.near == c.near) continue;
      _see(w, h.near, seen: false);
      _see(w, h.far, seen: false);
    }
    final camp = t.camp;
    t.camp = away.first;
    _stand(w);
    w.people.step(w);
    expect(t.raftAt, isNull);
    c.tribe = 77;
    t
      ..camp = camp
      ..raftTime = People.raftNeed;
    _stand(w);
    w.people.step(w);
    expect(t.knowsRaft, isFalse);
    expect(t.raftAt, c.near);
    expect(w.people.crossingAt(c.near), same(c));
    expect(w.people.crossings, [same(c)]);
    expect(c.work, 2);
    expect(c.tribe, t.id);
  });

  test('a world saved the step the first raft comes ready goes on alike', () {
    final r = _rafters(raft: false), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: People.raftTrips - 1);
    t.raftAt = c.near;
    final p = _grown(w).first, size = w.land.size;
    _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
    p
      ..task = Task.raft
      ..rest = 0;
    final back = _read(w);
    final notes = w.people.step(w), again = back.people.step(back);
    final u = back.people.tribe!;
    expect(t.knowsRaft, isTrue);
    expect(u.knowsRaft, isTrue);
    expect(
      [for (final k in u.knowledge.entries) k.toJson()],
      [for (final k in t.knowledge.entries) k.toJson()],
    );
    expect(
      _learnt(again).map((n) => n.args),
      _learnt(notes).map((n) => n.args),
    );
    expect(_learnt(again), hasLength(1));
    expect(_tied(again), isEmpty);
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });

  test('the first raft ready sends the news to a neighbour', () {
    final r = _rafters(raft: false), w = r.w, t = w.people.tribe!;
    final other = Tribe(
      id: 77,
      people: [_soul(77)],
      camp: t.camp,
      arrivedYear: 0,
      arrivedCount: 1,
    );
    w.people.tribes.add(other);
    final c = _cross(w, r.s, ready: false, work: People.raftTrips - 1);
    t.raftAt = c.near;
    final p = _grown(w).first, size = w.land.size;
    _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
    p
      ..task = Task.raft
      ..rest = 0;
    w.people.step(w);
    expect(t.knowsRaft, isTrue);
    expect(other.knowsRaft, isFalse);
    w.people.year(w, w.year! + 1);
    expect(other.knowsRaft, isTrue, reason: 'told by the tribe that tied');
  });

  test('rafts told end the need that year, if not known before', () {
    final w = _faced();
    final t = w.people.tribe!..raftTime = 50;
    w.people.sent.send(t.id, w.year!, Known(Knowing.raft, year: w.year!));
    w.people.year(w, w.year!);
    expect(t.knowsRaft, isTrue);
    expect(t.raftTime, 0);
    t.raftTime = 30;
    w.people.sent.send(t.id, w.year!, Known(Knowing.raft, year: w.year!));
    w.people.year(w, w.year!);
    expect(t.raftTime, 30, reason: 'known before');
  });

  test('the need and the first take-up draw nothing', () {
    final a = _rafters(raft: false), b = _rafters(raft: false);
    a.w.people.tribe!.raftTime = People.raftNeed;
    for (var k = 0; k < 3; k++) {
      a.w.people.step(a.w);
      b.w.people.step(b.w);
    }
    expect(a.w.people.tribe!.raftAt, isNotNull, reason: 'a raft was taken up');
    expect(a.w.people.crossings, hasLength(1));
    expect(b.w.people.crossings, isEmpty);
    expect(a.w.people.tribe!.raftTime, lessThan(People.raftNeed));
    expect(a.w.people.tribe!.knowsRaft, isFalse);
    expect(b.w.people.tribe!.knowsRaft, isFalse);
    expect(a.w.people.random.state, b.w.people.random.state);
  });

  test('the need and the knowing read back', () {
    final w = _faced();
    final t = w.people.tribe!;
    expect(t.toJson().containsKey('raftTime'), isFalse);
    t
      ..raftTime = 12.5
      ..knowledge.add(const Known(Knowing.raft, year: 9));
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>;
    final back = Tribe.fromJson(json);
    expect(back.raftTime, 12.5);
    expect(back.knowsRaft, isTrue);
    json.remove('raftTime');
    expect(Tribe.fromJson(json).raftTime, 0);
  });
}

/// A ready crossing of [w]'s tribe over [s], the map read anew.
Ferry _cross(World w, Shore s, {bool ready = true, int work = 0}) {
  final c = Ferry(
    near: s.near,
    far: s.far,
    tribe: w.people.tribe!.id,
    ready: ready,
    work: work,
    year: ready ? w.year : null,
  );
  w.people.crossings.add(c);
  w.people.crossingsChanged();
  return c;
}

/// [w] read back from its JSON, as from disk.
World _read(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

void _onMap() {
  test('the people come in on dry land, not afloat on a ready raft', () {
    final land = _land(water: _columns(9, 10, Water.river));
    final m = PeopleMap(
      land,
      NatureMap(land),
      crossings: [(near: _at(8, 0), far: _at(11, 0))],
    );
    final arrival = m.arrivalCell();
    expect(arrival, isNot(-1));
    expect(m.afloat[arrival], isFalse);
    expect(land.water[arrival], Water.none);
  });

  test('a ready crossing is walked water: one piece, news by one', () {
    final m = PeopleMap(
      _land(water: _columns(9, 10, Water.river)),
      NatureMap(_land(water: _columns(9, 10, Water.river))),
      crossings: [(near: _at(8, 5), far: _at(11, 5))],
    );
    for (final x in [9, 10]) {
      expect(m.walk[_at(x, 5)], isTrue);
      expect(m.afloat[_at(x, 5)], isTrue);
    }
    expect(m.afloat.where((a) => a), hasLength(2));
    expect(m.walk[_at(9, 6)], isFalse);
    expect(m.pieces.cells, hasLength(1));
    expect(m.waysTo(_at(0, 5))[_at(19, 5)], 19);
    final news = m.newsSteps(_at(8, 5));
    expect(news[_at(9, 5)], 1);
    expect(news[_at(10, 5)], 2);
    expect(m.stoneAt(_at(9, 5)), 0, reason: 'no pebbles on the water');
    expect(m.stoneAt(_at(10, 5)), 0);
    expect(m.shores, isEmpty, reason: 'the pieces are one: no shore between');
  });

  test('without a crossing the map is as it was', () {
    final land = _land(water: _columns(9, 10, Water.river));
    final m = PeopleMap(land, NatureMap(land));
    expect(m.afloat.where((a) => a), isEmpty);
    expect(m.pieces.cells, hasLength(2));
    expect(m.shores, isNotEmpty);
    expect(m.stoneAt(_at(9, 5)), 0);
  });

  test('a ready crossing between two islands leaves no shore between', () {
    // Two islands in a sea: a column of sea 3 wide cut by a crossing of 2.
    final land = _land(water: _columns(9, 10, Water.sea));
    final nature = NatureMap(land);
    final apart = PeopleMap(land, nature);
    expect(apart.shores, hasLength(2 * _size));
    final joined = PeopleMap(
      land,
      nature,
      crossings: [(near: _at(8, 5), far: _at(11, 5))],
    );
    expect(joined.shores.where((s) => s.near ~/ _size == 5), isEmpty);
    expect(
      joined.shores.where(
        (s) => joined.pieces.id[s.near] != joined.pieces.id[s.far],
      ),
      isEmpty,
    );
  });
}

void _withPeople() {
  test('a crossing in the people is on the map, anew once changed', () {
    final w = _faced(), s = _homeShores(w).first;
    final before = w.people.mapOf(w);
    expect(w.people.mapOf(w), same(before));
    final c = _cross(w, s);
    final m = w.people.mapOf(w);
    expect(m, isNot(same(before)));
    expect(w.people.mapOf(w), same(m));
    for (final i in c.water(m.size)) {
      expect(m.afloat[i], isTrue);
      expect(m.walk[i], isTrue);
    }
    expect(w.people.crossingAt(s.near), same(c));
    expect(w.people.crossingAt(s.far), isNull);
    expect(m.pieces.id[s.near], m.pieces.id[s.far]);
    // Drink and food are read off the new map.
    final drink = w.people.drinkOf(w);
    expect(w.people.drinkOf(w), same(drink));
    w.people.step(w);
    final food = w.people.foodOf(w)!;
    for (final i in c.water(m.size)) {
      for (final f in Food.values) {
        expect(food.most(f, i), 0, reason: '$f on the raft');
        expect(food.of(f, i), 0);
      }
    }
  });

  test('an unready crossing does not join the land', () {
    final w = _faced(), s = _homeShores(w).first;
    _cross(w, s, ready: false, work: 1);
    final m = w.people.mapOf(w);
    expect(m.afloat.where((a) => a), isEmpty);
    expect(m.pieces.id[s.near], isNot(m.pieces.id[s.far]));
  });

  test('the volcano keeps the ready crossings in the new map', () {
    final w = _faced(), s = _homeShores(w).first;
    final c = _cross(w, s);
    w.people.reland(
      w.land,
      w.nature,
      w.nature.map,
      presetCold: w.conditions.preset.cold,
    );
    final m = w.people.mapOf(w);
    for (final i in c.water(m.size)) {
      expect(m.afloat[i], isTrue);
    }
    expect(w.people.mapOf(w), same(m));
  });

  test('landFeedsAnother and animals see the pieces as they are', () {
    final w = _faced(), s = _homeShores(w).first;
    final t = w.people.tribe!;
    final m0 = w.people.mapOf(w);
    final home = m0.pieces.cells[m0.pieces.id[t.camp]];
    final water = s.far ~/ m0.size == s.near ~/ m0.size
        ? (s.far - s.near).abs() - 1
        : (s.far - s.near).abs() ~/ m0.size - 1;
    final both = home + m0.pieces.cells[m0.pieces.id[s.far]] + water;
    // Two tribes' worth of the joined land, no more than the camp's alone.
    final per = both ~/ 2;
    expect(home, lessThan(2 * per));
    expect(landFeedsAnother(m0, t.camp, [t], perTribe: per), isFalse);
    final animals = w.nature.map.piecesFor(0).id.toList();
    final c = _cross(w, s);
    final m1 = w.people.mapOf(w);
    expect(m1.pieces.cells[m1.pieces.id[t.camp]], both);
    expect(c.water(m1.size), hasLength(water));
    expect(landFeedsAnother(m1, t.camp, [t], perTribe: per), isTrue);
    w.people.step(w);
    expect(w.nature.map.piecesFor(0).id, animals);
  });
}

/// Puts the first grown one of [w]'s tribe on the water of [c].
void _onWater(World w, Ferry c) {
  final size = _size0(w), at = c.water(size).first;
  _put(
    w.people.tribe!.people.firstWhere((q) => !q.child),
    at % size + 0.5,
    at ~/ size + 0.5,
  );
}

void _keeps() {
  test('lava on the water of a ready crossing takes it, people step off', () {
    final w = _faced(), s = _homeShores(w).first;
    final c = _cross(w, s);
    final t = w.people.tribe!..raftAt = s.near;
    _stand(w);
    _onWater(w, c);
    final map = w.people.mapOf(w);
    w.nature.forest.lava[c.water(map.size).last] = 5;
    w.people.step(w);
    expect(w.people.crossings, isEmpty);
    expect(t.raftAt, isNull);
    final now = w.people.mapOf(w);
    expect(now, isNot(same(map)));
    expect(now.afloat.where((a) => a), isEmpty);
    for (final q in t.people) {
      expect(now.walk[q.y.floor() * now.size + q.x.floor()], isTrue);
    }
  });

  test('who rides a raft lava takes steps off at the landing nearer it', () {
    for (final (at, landing) in [(0.2, true), (0.8, false)]) {
      final w = _faced(), s = _homeShores(w).first;
      final c = _cross(w, s)..at = at;
      _stand(w);
      final rider = w.people.tribe!.people.firstWhere((q) => !q.child);
      c.riders.add(rider.id);
      final size = _size0(w);
      w.nature.forest.lava[c.water(size).last] = 5;
      w.people.step(w);
      expect(w.people.crossings, isEmpty);
      expect(
        rider.y.floor() * size + rider.x.floor(),
        landing ? s.near : s.far,
        reason: 'raft at $at',
      );
    }
  });

  test('a hungry mover waiting at a landing for a raft eats what the cell '
      'has, and keeps their place in its queue', () {
    final w = _faced(), size = _size0(w), food = w.people.food!;
    double worth(int i) => Food.values
        .where((f) => !f.poisonable)
        .fold(0.0, (a, f) => a + food.of(f, i) * f.worth);
    final s = _homeShores(w).firstWhere((s) => worth(s.near) > 0);
    final c = _cross(w, s)..at = 1;
    void away() => c
      ..at = 1
      ..heading = 0;
    _stand(w);
    final p = w.people.tribe!.people.firstWhere((q) => !q.child);
    _put(p, s.near % size + 0.5, s.near ~/ size + 0.5);
    p
      ..tx = s.far % size + 0.5
      ..ty = s.far ~/ size + 0.5
      ..task = Task.move;
    var queued = false;
    for (var k = 0; k < 40 && !queued; k++) {
      away();
      w.people.step(w);
      queued = c.queue.any((q) => q.id == p.id);
    }
    expect(queued, isTrue, reason: 'they wait');
    expect(p.y.floor() * size + p.x.floor(), s.near);
    p
      ..hunger = 2 * Feeding.hungry
      ..pack = 0;
    final had = worth(s.near), was = p.hunger;
    away();
    w.people.step(w);
    expect(c.queue.map((q) => q.id), contains(p.id), reason: 'they wait on');
    expect(p.hunger, lessThan(was), reason: 'they ate');
    expect(worth(s.near), lessThan(had), reason: 'off the landing');
  });

  test('by fire at a landing one waiting runs on their own island, out '
      'of the queue, and one on the raft rides over', () {
    /// A world with a ready crossing whose near landing has a grown tree
    /// a step or two off on its island, one of its tribe there bound for
    /// the far landing, the raft by it; and what lights that tree.
    (World, Ferry, Person, void Function()) waiting() {
      final w = _faced(), size = _size0(w), forest = w.nature.forest;
      for (final s in _homeShores(w)) {
        final c = _cross(w, s)..at = 1;
        final m = w.people.mapOf(w);
        final isle = m.isles.id[s.near];
        final tree = [
          for (var i = 0; i < forest.tree.length; i++)
            if (forest.adult(i) &&
                m.isles.id[i] == isle &&
                max(
                      (i % size - s.near % size).abs(),
                      (i ~/ size - s.near ~/ size).abs(),
                    ) <=
                    2)
              i,
        ].firstOrNull;
        if (tree == null) {
          w.people.crossings.remove(c);
          w.people.crossingsChanged();
          continue;
        }
        _stand(w);
        final p = w.people.tribe!.people.firstWhere((q) => !q.child);
        _put(p, s.near % size + 0.5, s.near ~/ size + 0.5);
        p
          ..tx = s.far % size + 0.5
          ..ty = s.far ~/ size + 0.5
          ..task = Task.move;
        void light() {
          w.nature.fire.igniteAt(
            tree,
            forest,
            w.nature.wildlife,
            WorldRandom(1),
            cause: FireCause.lightning,
          );
          expect(w.nature.fire.burning, isTrue);
        }

        return (w, c, p, light);
      }
      throw StateError('no landing with a grown tree by it');
    }

    // With no fire the one waiting goes over.
    var (w, c, p, light) = waiting();
    var rode = false;
    for (var k = 0; k < 40 && !rode; k++) {
      w.people.step(w);
      rode = c.riders.contains(p.id);
    }
    expect(rode, isTrue, reason: 'with no fire');

    /// The cell [q] stands on.
    int cell(Person q) => q.y.floor() * _size0(w) + q.x.floor();

    // One waiting, the raft kept by the far landing, and the fire lit then:
    // once they notice it they run on their island and wait no more.
    (w, c, p, light) = waiting();
    void away() => c
      ..at = 1
      ..heading = 0;
    var m = w.people.mapOf(w);
    final isle = m.isles.id[c.near];
    var queued = false;
    for (var k = 0; k < 40 && !queued; k++) {
      away();
      w.people.step(w);
      queued = c.queue.any((q) => q.id == p.id);
    }
    expect(queued, isTrue, reason: 'they wait');
    light();
    var ran = 0;
    for (var k = 0; k < 400 && ran < 20; k++) {
      away();
      w.people.step(w);
      expect(w.people.tribe!.people, contains(p), reason: 'step $k');
      if (!p.fleeing) {
        expect(ran, 0, reason: 'they run till the fire is out, step $k');
        continue;
      }
      ran++;
      expect(c.queue.map((q) => q.id), isNot(contains(p.id)), reason: '$k');
      expect(m.afloat[cell(p)], isFalse, reason: 'step $k');
      expect(m.isles.id[cell(p)], isle, reason: 'step $k');
      expect(m.isles.id[p.ty.floor() * _size0(w) + p.tx.floor()], isle);
    }
    expect(ran, greaterThan(0), reason: 'they noticed the fire');

    // One on the raft by the landing as the fire comes: it takes them
    // over, and they run, if they must, not from it but once off it, on
    // the land they stand on.
    (w, c, p, light) = waiting();
    m = w.people.mapOf(w);
    c
      ..at = 0
      ..riders.add(p.id);
    light();
    var over = false;
    for (var k = 0; k < 400; k++) {
      w.people.step(w);
      if (!w.people.tribes.any((t) => t.people.contains(p))) break;
      if (c.riders.contains(p.id)) {
        expect(p.fleeing, isFalse, reason: 'step $k');
        continue;
      }
      over = over || cell(p) == c.far;
      if (!p.fleeing) continue;
      final isle = m.isles.id[cell(p)];
      expect(isle, greaterThanOrEqualTo(0), reason: 'step $k');
      expect(m.isles.id[p.ty.floor() * _size0(w) + p.tx.floor()], isle);
    }
    expect(over, isTrue, reason: 'the raft took them over');
  });

  test('heat or lava on a landing takes the crossing too', () {
    var w = _faced(), s = _homeShores(w).first;
    _cross(w, s);
    w.nature.volcano.heat[s.near] = 5;
    w.people.step(w);
    expect(w.people.crossings, isEmpty, reason: 'heat on the near landing');
    w = _faced();
    s = _homeShores(w).first;
    _cross(w, s);
    w.nature.forest.lava[s.far] = 5;
    w.people.step(w);
    expect(w.people.crossings, isEmpty, reason: 'lava on the far landing');
  });

  test('a crossing none is tying and no work in is gone, else kept', () {
    final w = _faced(), s = _homeShores(w).first;
    _cross(w, s, ready: false);
    w.people.step(w);
    expect(w.people.crossings, isEmpty, reason: 'nobody ties it');
    final c = _cross(w, s, ready: false);
    w.people.tribe!.raftAt = s.near;
    w.people.step(w);
    expect(w.people.crossings, [c], reason: 'its tribe ties it');
    w.people.tribe!.raftAt = null;
    c.work = 1;
    w.people.step(w);
    expect(w.people.crossings, [c], reason: 'work is in it');
  });
}

void _saved() {
  test('crossings are written and read', () {
    final w = _faced(), s = _homeShores(w).first;
    expect(w.people.toJson().containsKey('crossings'), isFalse);
    final c = _cross(w, s, work: 3);
    final json =
        jsonDecode(jsonEncode(w.people.toJson())) as Map<String, Object?>;
    final back = World.fromJson(
      jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>,
    ).people.crossings.single;
    expect(
      [back.near, back.far, back.tribe, back.work, back.ready, back.year],
      [c.near, c.far, c.tribe, 3, true, w.year],
    );
    expect(json['crossings'], hasLength(1));
    expect(Ferry.fromJson({'near': 1}), isNull);
    expect(Ferry.fromJson({'far': 1}), isNull);
    expect(Ferry.fromJson({'near': 1, 'far': 3, 'tribe': 2}), isNotNull);
    json.remove('crossings');
    final cells = w.land.size * w.land.size;
    expect(People.fromJson(json, w.seed, cells: cells).crossings, isEmpty);
    // A landing off the axis, or too far, or too near, is not read.
    for (final far in [s.near + w.land.size + 2, s.near + 1, s.near + 9]) {
      json['crossings'] = [
        {'near': s.near, 'far': far},
      ];
      expect(
        People.fromJson(json, w.seed, cells: cells).crossings,
        isEmpty,
        reason: 'far $far',
      );
    }
    final t = w.people.tribe!..raftAt = s.near;
    final tribe = Tribe.fromJson(
      jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>,
    );
    expect(tribe.raftAt, s.near);
    expect(
      Tribe(people: [], camp: 0, arrivedYear: 0, arrivedCount: 0).raftAt,
      isNull,
    );
  });

  test('a world read back with people on a raft mid-way over and one '
      'waiting goes on as it would', () {
    final w = _faced(), s = _homeShores(w).first;
    final c = _cross(w, s);
    _stand(w);
    final size = _size0(w);
    final grown = w.people.tribe!.people.where((q) => !q.child).toList();
    final rider = grown[0], waiting = grown[1];
    // The one waiting goes over too, to the far landing.
    _put(waiting, s.near % size + 0.5, s.near ~/ size + 0.5);
    waiting
      ..tx = s.far % size + 0.5
      ..ty = s.far ~/ size + 0.5
      ..task = Task.move;
    c
      ..at = 0.4
      ..heading = 1
      ..riders.add(rider.id)
      ..queue.add((id: waiting.id, far: false));
    final back = _read(w);
    final b = back.people.crossings.single;
    expect(
      [b.at, b.heading, b.riders, b.queue],
      [
        0.4,
        1,
        [rider.id],
        [(id: waiting.id, far: false)],
      ],
    );
    var ashore = false, rode = false;
    for (var k = 0; k < 40; k++) {
      w.people.step(w);
      back.people.step(back);
      if (!c.riders.contains(rider.id)) ashore = true;
      if (c.riders.contains(waiting.id)) rode = true;
    }
    expect(ashore, isTrue, reason: 'the rider stepped off');
    expect(rode, isTrue, reason: 'the one waiting went over');
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });

  test('a raft on its way as the last of its people die comes to its '
      'landing empty and lies there', () {
    final w = _faced(), s = _homeShores(w).first;
    final c = _cross(w, s);
    final rider = w.people.tribe!.people.first;
    c
      ..at = 0.4
      ..heading = 1
      ..riders.add(rider.id);
    w.people.tribes.clear();
    for (var k = 0; k < 40; k++) {
      w.people.step(w);
    }
    expect(w.people.tribes, isEmpty);
    expect([c.at, c.was, c.heading, c.riders], [1, 1, 0, isEmpty]);
  });

  test('a world read back with a ready crossing goes on as it would', () {
    final w = _faced(), s = _homeShores(w).first;
    final c = _cross(w, s);
    w.people.tribe!.raftAt = s.near;
    final back = _read(w);
    final m = back.people.mapOf(back);
    for (final i in c.water(m.size)) {
      expect(m.afloat[i], isTrue);
    }
    expect(m.pieces.id[s.near], m.pieces.id[s.far]);
    for (var k = 0; k < 40; k++) {
      w.people.step(w);
      back.people.step(back);
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });
}

/// The shores of [w]'s camp piece whose near landing lies within
/// [Feeding.reach] steps of the camp.
List<Shore> _handy(World w) {
  final t = w.people.tribe;
  if (t == null) return const [];
  final ways = w.people.mapOf(w).waysTo(t.camp);
  return [
    for (final s in _homeShores(w))
      if (ways[s.near] <= Feeding.reach) s,
  ];
}

(Preset, int)? _handyFound;

/// A world whose tribe camps within reach of a landing facing another land.
World _handyWorld() {
  if (_handyFound case (final preset, final seed)?) {
    return _arrived(preset, seed);
  }
  for (final preset in [Preset.archipelago, Preset.delta, Preset.lakeland]) {
    for (var seed = 1; seed <= 8; seed++) {
      final w = _arrived(preset, seed);
      if (_handy(w).isNotEmpty) {
        _handyFound = (preset, seed);
        return w;
      }
    }
  }
  throw StateError('no world whose camp is by a landing');
}

/// A world whose tribe knows stone, and rafts if [raft], camps by a
/// landing facing another land ([Shore]), with wood by every landing of
/// its piece and all of them seen, and stands at the camp.
({World w, Shore s}) _rafters({bool raft = true}) {
  final w = _handyWorld();
  final t = w.people.tribe!;
  final s = _handy(w).first;
  for (final h in _homeShores(w)) {
    _bare(w, h.near);
  }
  for (final h in _homeShores(w)) {
    _trunk(w, _wooded(w, h.near));
    _see(w, h.near);
    _see(w, h.far);
  }
  t.knowledge.add(Known(Knowing.stone, year: w.year!));
  if (raft) t.knowledge.add(Known(Knowing.raft, year: w.year!));
  _stand(w);
  return (w: w, s: s);
}

/// The shores [People.raftSite] may choose from for [w]'s tribe, worked
/// out here.
List<Shore> _candidates(World w) {
  final t = w.people.tribe!, m = w.people.mapOf(w);
  final ways = m.waysTo(t.camp), home = m.pieces.id[t.camp];
  final fog = w.people.fog!;
  return [
    for (final s in m.shores)
      if (ways[s.near] <= Feeding.reach &&
          m.pieces.id[s.near] == home &&
          m.pieces.id[s.far] != home &&
          fog.isSeen(s.near) &&
          fog.isSeen(s.far) &&
          People.woodBy(m, w.nature.forest, s.near) != null)
        s,
  ];
}

/// The grown ones of [w]'s tribe.
List<Person> _grown(World w) => [
  for (final q in w.people.tribe!.people)
    if (!q.child) q,
];

/// The lines about rafts tied among [notes].
List<NatureNote> _tied(List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == ChronicleEvent.tiedRaft) n,
];

void _rafting() {
  test('raftSite takes the pair with the most food across, then the first', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final all = _candidates(w);
    expect(all, isNotEmpty);
    final m = w.people.mapOf(w), food = w.people.foodOf(w)!;
    final fog = w.people.fog!;
    double across(Shore s) => t.foodAround(s.far, m, food, seen: fog.isSeen);
    var want = all.first;
    for (final s in all.skip(1)) {
      final a = across(s), b = across(want);
      if (a > b ||
          (a == b &&
              (s.near < want.near ||
                  (s.near == want.near && s.far < want.far)))) {
        want = s;
      }
    }
    expect(w.people.raftSite(w, t), want);
    // A pair across land not seen, or with no wood by its landing, is none.
    for (final s in all) {
      _see(w, s.far, seen: false);
    }
    expect(w.people.raftSite(w, t), isNull);
    for (final s in all) {
      _see(w, s.far);
      _bare(w, s.near);
    }
    expect(w.people.raftSite(w, t), isNull);
  });

  test('raftSite leaves a ready one and another living tribe\'s, takes a '
      'forsaken one', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final best = w.people.raftSite(w, t)!;
    final ready = _cross(w, best);
    final next = w.people.raftSite(w, t);
    expect(next?.near, isNot(best.near), reason: 'a ready one is not tied');
    ready
      ..ready = false
      ..work = 2
      ..tribe = 77;
    w.people.crossingsChanged();
    expect(w.people.raftSite(w, t), best, reason: 'a forsaken one is taken');
    final other = Tribe(
      id: 77,
      people: [t.people.first],
      camp: 0,
      arrivedYear: 0,
      arrivedCount: 1,
    )..raftAt = best.near;
    w.people.tribes.add(other);
    expect(w.people.raftSite(w, t)?.near, isNot(best.near));
    other.people.clear();
    expect(w.people.raftSite(w, t), best, reason: 'its tribe is gone');
  });

  test('a tribe in need starts a crossing at its site, or none', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final site = w.people.raftSite(w, t)!;
    t.raftTime = People.raftAgain;
    w.people.step(w);
    expect(t.raftAt, site.near);
    expect(t.raftTime, 0);
    final c = w.people.crossingAt(site.near)!;
    expect([c.far, c.tribe, c.ready, c.work], [site.far, t.id, false, 0]);
    // Under way: nothing new while it ties.
    t.raftTime = People.raftAgain;
    final before = w.people.crossings.length;
    w.people.step(w);
    expect(w.people.crossings, hasLength(before));
    // On its way: nothing at all.
    t
      ..raftAt = null
      ..route.add(t.camp)
      ..raftTime = People.raftAgain;
    w.people.crossings.clear();
    w.people.step(w);
    expect(t.raftAt, isNull);
    expect(w.people.crossings, isEmpty);
    // No site: no raftAt and the need starts again.
    final v = _rafters();
    final u = v.w.people.tribe!..raftTime = People.raftAgain;
    for (final h in _homeShores(v.w)) {
      _bare(v.w, h.near);
    }
    v.w.people.step(v.w);
    expect(u.raftAt, isNull);
    expect(u.raftTime, 0);
  });

  test('a forsaken crossing is tied on from its work', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final site = w.people.raftSite(w, t)!;
    final c = Ferry(near: site.near, far: site.far, tribe: 77, work: 2);
    w.people.crossings.add(c);
    w.people.crossingsChanged();
    t.raftTime = People.raftAgain;
    w.people.step(w);
    expect(t.raftAt, site.near);
    expect(w.people.crossings, [same(c)]);
    expect([c.work, c.tribe], [2, t.id]);
  });

  test(
    'send: a grown, fed one at the camp goes to the wood by the landing',
    () {
      final r = _rafters(), w = r.w, t = w.people.tribe!;
      final c = _cross(w, r.s, ready: false);
      t.raftAt = c.near;
      final rafting = w.people.raftingOf(w, t);
      final p = _grown(w).first;
      final m = w.people.mapOf(w);
      final wood = People.woodBy(m, w.nature.forest, c.near)!;
      p.pack = 0;
      expect(rafting.send(p, w.people.random), isTrue);
      expect(p.task, Task.raft);
      expect(cellAt(p.tx, p.ty, m.size), wood);
      expect(p.pack, greaterThan(0), reason: 'food for the shift');
    },
  );

  test('send: not a child, a hungry one, a fourth hand, nor a tribe on '
      'its way, and the random numbers stay', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false);
    t.raftAt = c.near;
    final rafting = w.people.raftingOf(w, t);
    final random = w.people.random, state = random.state;
    final grown = _grown(w);
    expect(grown.length, greaterThan(People.raftHands));
    final child = t.people.firstWhere((q) => q.child);
    expect(rafting.send(child, random), isFalse);
    final hungry = grown.first..hunger = Feeding.hungry + 1;
    expect(rafting.send(hungry, random), isFalse);
    hungry.hunger = 0;
    t.moving = true;
    expect(rafting.send(grown[1], random), isFalse);
    t.moving = false;
    for (final q in grown.skip(1).take(People.raftHands)) {
      q.task = Task.raft;
    }
    expect(rafting.send(grown.first, random), isFalse, reason: 'fourth hand');
    expect(random.state, state);
    t.raftAt = null;
    for (final q in grown) {
      q.task = Task.rest;
    }
    expect(rafting.send(grown.first, random), isFalse, reason: 'ties none');
    expect(random.state, state);
  });

  test('send: a landing out of reach takes no food and draws nothing', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: 1);
    t.raftAt = c.near;
    final m = w.people.mapOf(w), ways = m.waysTo(c.near);
    final away = [
      for (var i = 0; i < m.walk.length; i++)
        if (m.walk[i] &&
            m.pieces.id[i] == m.pieces.id[c.near] &&
            ways[i] > Feeding.reach)
          i,
    ];
    expect(away, isNotEmpty);
    t.camp = away.first;
    _stand(w);
    final p = _grown(w).first..pack = 0;
    final random = w.people.random, state = random.state;
    expect(w.people.raftingOf(w, t).send(p, random), isFalse);
    expect(p.pack, 0);
    expect(random.state, state);
  });

  test('raftSite leaves a shore the tribe across ties the other way', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final best = w.people.raftSite(w, t)!;
    w.people.crossings.add(
      Ferry(near: best.far, far: best.near, tribe: 77, work: 1),
    );
    w.people.crossingsChanged();
    expect(w.people.raftSite(w, t), best, reason: 'forsaken: no one ties it');
    w.people.tribes.add(
      Tribe(
        id: 77,
        people: [t.people.first],
        camp: 0,
        arrivedYear: 0,
        arrivedCount: 1,
      )..raftAt = best.far,
    );
    expect(w.people.raftSite(w, t), isNot(best));
  });

  test('a tribe lets go of a raft whose landings the land joined', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: 2);
    t.raftAt = c.near;
    _cross(w, (near: c.far, far: c.near));
    expect(
      w.people.mapOf(w).pieces.id[c.near],
      w.people.mapOf(w).pieces.id[c.far],
    );
    w.people.step(w);
    expect(t.raftAt, isNull);
    expect(c.work, 2, reason: 'the work stays in it');
    expect(c.ready, isFalse);
  });

  test(
    'arrive: at the wood carry poles to the landing, at it count a trip',
    () {
      final r = _rafters(), w = r.w, t = w.people.tribe!;
      final c = _cross(w, r.s, ready: false);
      t.raftAt = c.near;
      final rafting = w.people.raftingOf(w, t);
      final m = w.people.mapOf(w), size = m.size;
      final wood = People.woodBy(m, w.nature.forest, c.near)!;
      final p = _grown(w).first;
      expect(wood, isNot(c.near));
      _put(p, wood % size + 0.5, wood ~/ size + 0.5);
      p.task = Task.raft;
      expect(rafting.arrive(p, w.people.random), isTrue);
      expect(p.task, Task.raft);
      expect(cellAt(p.tx, p.ty, size), c.near);
      expect(c.work, 0, reason: 'poles carried, not yet laid');
      _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
      p.task = Task.raft;
      expect(rafting.arrive(p, w.people.random), isTrue);
      expect(c.work, 1);
      expect(p.rest, People.boneWork);
      expect(p.task, Task.raft);
      expect(cellAt(p.tx, p.ty, size), wood, reason: 'back to the wood after');
      // Hungry with nothing to eat: home.
      _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
      p
        ..task = Task.raft
        ..hunger = Feeding.hungry + 1
        ..pack = 0;
      expect(rafting.arrive(p, w.people.random), isTrue);
      expect(c.work, 1);
      expect(p.task, Task.home);
      expect(cellAt(p.tx, p.ty, size), t.camp);
    },
  );

  test('the last trip ties the raft: ready, told, the pieces one', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: People.raftTrips - 1);
    t.raftAt = c.near;
    final p = _grown(w).first, size = w.land.size;
    _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
    p
      ..task = Task.raft
      ..rest = 0;
    final notes = w.people.step(w);
    expect(c.ready, isTrue);
    expect(c.year, w.year);
    expect(t.raftAt, isNull);
    final told = _tied(notes);
    expect(told, hasLength(1));
    expect(told.single.args['water'], c.kind(w.land).name);
    final m = w.people.mapOf(w);
    expect(m.pieces.id[c.near], m.pieces.id[c.far]);
  });

  test('a world saved on the step a raft comes ready goes on as it would, '
      'though nobody read the drink that step', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: People.raftTrips - 1);
    t.raftAt = c.near;
    // A pit under dig keeps the tribe from reading where it drinks.
    w.people.wells.add(Well(cell: t.camp, tribe: t.id));
    t.digAt = t.camp;
    // Trees on the banks: once the raft is tied its water cells drink.
    final size = w.land.size;
    final tree = w.nature.forest.tree.firstWhere((x) => x != null)!;
    final x0 = min(c.near % size, c.far % size) - 1;
    final x1 = max(c.near % size, c.far % size) + 1;
    final y0 = min(c.near ~/ size, c.far ~/ size) - 1;
    final y1 = max(c.near ~/ size, c.far ~/ size) + 1;
    for (var y = max(y0, 0); y <= min(y1, size - 1); y++) {
      for (var x = max(x0, 0); x <= min(x1, size - 1); x++) {
        w.nature.forest
          ..tree[y * size + x] = tree
          ..age[y * size + x] = tree.growYears.toDouble();
      }
    }
    w.people.drinkOf(w);
    final p = _grown(w).first;
    _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
    p
      ..task = Task.raft
      ..rest = 0;
    w.people.step(w);
    expect(c.ready, isTrue);
    expect(t.digAt, isNotNull, reason: 'the pit is still dug');
    final back = _read(w);
    for (var k = 0; k < 40; k++) {
      w.step();
      back.step();
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });

  test('a camp moved off leaves the work in the crossing, another goes on', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: 2);
    t.raftAt = c.near;
    final m = w.people.mapOf(w), ways = m.waysTo(c.near);
    final away = [
      for (var i = 0; i < m.walk.length; i++)
        if (m.walk[i] &&
            m.pieces.id[i] == m.pieces.id[c.near] &&
            ways[i] > Feeding.reach &&
            ways[i] < NatureMap.unreached)
          i,
    ];
    expect(away, isNotEmpty);
    // No other landing seen: this is the only crossing to take up.
    for (final h in _homeShores(w)) {
      if (h.near == c.near) continue;
      _see(w, h.near, seen: false);
      _see(w, h.far, seen: false);
    }
    final camp = t.camp;
    t.camp = away.first;
    _stand(w);
    w.people.step(w);
    expect(t.raftAt, isNull);
    expect(w.people.crossings, [same(c)]);
    expect(c.work, 2);
    t
      ..camp = camp
      ..raftTime = People.raftAgain;
    _stand(w);
    w.people.step(w);
    expect(t.raftAt, c.near);
    expect(c.work, 2);
  });

  test('a world saved half way through the work goes on as it would', () {
    final r = _rafters(), w = r.w, t = w.people.tribe!;
    final c = _cross(w, r.s, ready: false, work: 2);
    t.raftAt = c.near;
    final size = w.land.size;
    final wood = People.woodBy(w.people.mapOf(w), w.nature.forest, c.near)!;
    final p = _grown(w).first;
    _put(p, c.near % size + 0.5, c.near ~/ size + 0.5);
    p
      ..task = Task.raft
      ..rest = People.boneWork
      ..tx = wood % size + 0.5
      ..ty = wood ~/ size + 0.5;
    for (var k = 0; k < 3; k++) {
      w.people.step(w);
    }
    expect(p.task, Task.raft, reason: 'mid-work');
    final back = _read(w);
    for (var k = 0; k < 80; k++) {
      w.people.step(w);
      back.people.step(back);
    }
    expect(c.work, greaterThan(2), reason: 'the work went on');
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });

  test('a tribe that knows no rafts makes no raft and draws nothing', () {
    final a = _rafters(raft: false), b = _rafters(raft: false);
    b.w.people.tribe!.raftTime = People.raftAgain + 1;
    for (var k = 0; k < 6; k++) {
      a.w.people.step(a.w);
      b.w.people.step(b.w);
    }
    expect(b.w.people.tribe!.raftAt, isNull);
    expect(b.w.people.crossings, isEmpty);
    expect(a.w.people.random.state, b.w.people.random.state);
  });
}

void main() {
  _shores();
  _needs();
  _knows();
  _onMap();
  _withPeople();
  _keeps();
  _saved();
  _rafting();
  _isles();
}

/// A grown man, standing at the corner of the map.
Person _soul(int id) => Person(
  id: id,
  name: 'p$id',
  female: false,
  age: 20,
  life: 60,
  x: 0.5,
  y: 0.5,
);

/// A living tribe at [camp] (or a dead one), going to [goal] if given.
Tribe _tribe(int id, int camp, {int? goal, bool dead = false}) => Tribe(
  id: id,
  people: dead ? [] : [_soul(id)],
  camp: camp,
  arrivedYear: 0,
  arrivedCount: 1,
)..route.addAll([?goal]);

void _isles() {
  // Two banks of a sea strait in columns 9 and 10, joined by a raft.
  PeopleMap joined() {
    final land = _land(water: _columns(9, 10, Water.sea));
    return PeopleMap(
      land,
      NatureMap(land),
      crossings: [(near: _at(8, 5), far: _at(11, 5))],
    );
  }

  group('islands', () {
    test('a raft joins two islands into one piece', () {
      final m = joined();
      expect(m.pieces.cells, hasLength(1));
      expect(m.isles.cells, hasLength(2));
      expect(m.isles.id[_at(8, 5)], isNot(m.isles.id[_at(11, 5)]));
      expect(m.isles.id[_at(9, 5)], -1, reason: 'the water is no island');
      expect(m.isles.id[_at(3, 3)], m.isles.id[_at(8, 0)]);
    });

    test('without a raft the islands are the pieces', () {
      final land = _land(water: _columns(9, 10, Water.sea));
      final m = PeopleMap(land, NatureMap(land));
      expect(m.isles.id, m.pieces.id);
      expect(m.isles.cells, m.pieces.cells);
    });

    test('a ford does not part an island', () {
      final land = _land(water: _columns(9, 9, Water.river));
      final m = PeopleMap(land, NatureMap(land));
      expect(m.fords.where((f) => f), isNotEmpty);
      expect(m.pieces.cells, hasLength(1));
      expect(m.isles.cells, hasLength(1));
      expect(m.isles.id, m.pieces.id);
    });
  });

  group('landFeedsAnother with islands', () {
    final m = joined();
    final here = _at(3, 3), there = _at(15, 3);

    test('an island with no tribe on it feeds another', () {
      expect(landFeedsAnother(m, here, [_tribe(1, here)]), isTrue);
      expect(emptyIsles(m, here, [_tribe(1, here)]), {m.isles.id[there]});
    });

    test('not one with a tribe on it', () {
      expect(
        landFeedsAnother(m, here, [_tribe(1, here), _tribe(2, there)]),
        isFalse,
      );
    });

    test('not one a tribe goes to', () {
      final going = _tribe(2, here, goal: _at(14, 8));
      expect(landFeedsAnother(m, here, [_tribe(1, here), going]), isFalse);
    });

    test('a dead tribe on it counts not', () {
      final dead = _tribe(2, there, dead: true);
      final gone = _tribe(3, here, goal: there, dead: true);
      expect(landFeedsAnother(m, here, [_tribe(1, here), dead, gone]), isTrue);
    });

    test('without a raft as before', () {
      final land = _land(water: _columns(9, 10, Water.sea));
      final apart = PeopleMap(land, NatureMap(land));
      expect(landFeedsAnother(apart, here, [_tribe(1, here)]), isFalse);
      expect(emptyIsles(apart, here, [_tribe(1, here)]), isEmpty);
      expect(
        landFeedsAnother(apart, here, [_tribe(1, here)], perTribe: 60),
        isTrue,
      );
    });

    test('off the islands nothing is empty', () {
      expect(emptyIsles(m, _at(9, 5), [_tribe(1, here)]), isEmpty);
      expect(landFeedsAnother(m, _at(9, 5), [_tribe(1, here)]), isFalse);
    });
  });
}
