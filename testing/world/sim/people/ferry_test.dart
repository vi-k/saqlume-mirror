import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/ferry.dart';
import 'package:saqlume/world/sim/people/ferrying.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/walking.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _size = 20;

int _at(int x, int y) => y * _size + x;

/// A meadow [_size] across with the sea down the columns [from] to [to],
/// and a ready raft across it on row 5; the cells [dry] are land.
({PeopleMap m, Ferry c}) _strait(int from, int to, {Set<int> dry = const {}}) {
  const n = _size * _size;
  final land = WorldLand(
    size: _size,
    inside: List.filled(n, true),
    height: List.filled(n, 1),
    ground: List.filled(n, Ground.meadow),
    water: [
      for (var i = 0; i < n; i++)
        i % _size >= from && i % _size <= to && !dry.contains(i)
            ? Water.sea
            : Water.none,
    ],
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
  final c = Ferry(
    near: _at(from - 1, 5),
    far: _at(to + 1, 5),
    tribe: 0,
    ready: true,
    year: 1,
  );
  final m = PeopleMap(
    land,
    NatureMap(land),
    crossings: [(near: c.near, far: c.far)],
  );
  return (m: m, c: c);
}

/// A tribe of [count] people at ([x], [y]), moving its camp to the cell
/// ([toX], [toY]).
Tribe _bound(int count, double x, int toX, {double y = 5.5, int toY = 5}) {
  final people = [
    for (var k = 0; k < count; k++)
      Person(
          id: k + 1,
          name: 'P$k',
          female: k.isEven,
          age: 25,
          life: 50,
          x: x,
          y: y,
        )
        ..tx = toX + 0.5
        ..ty = toY + 0.5
        ..task = Task.move,
  ];
  return Tribe(
    people: people,
    camp: _at(toX, toY),
    arrivedYear: 1,
    arrivedCount: people.length,
  );
}

/// Steps [t] on [m] with its raft [c] for [steps] steps, telling [each]
/// after every one. Who has come to the camp stays there.
void _run(
  PeopleMap m,
  Ferry c,
  Tribe t,
  int steps, [
  void Function(int step)? each,
]) {
  final r = WorldRandom(1);
  for (var k = 0; k < steps; k++) {
    final ferrying = Ferrying([c], _size);
    walkPeople(t, m, Nature.stepSeconds, r, ferrying: ferrying);
    final byId = {for (final p in t.people) p.id: p};
    ferrying.step((id) => byId[id], Nature.stepSeconds);
    for (final p in t.people) {
      if (p.task == Task.rest) p.rest = 1e9;
    }
    each?.call(k);
  }
}

int _cell(Person p) => p.y.floor() * _size + p.x.floor();

void main() {
  test('one bound over waits at the landing, rides and steps off over the '
      'water', () {
    for (final to in [10, 11]) {
      final (:m, :c) = _strait(10, to);
      final t = _bound(1, 7.5, 16);
      final p = t.people.single;
      int? boardedFrom;
      var last = _cell(p);
      _run(m, c, t, 400, (_) {
        if (c.riders.contains(p.id)) {
          boardedFrom ??= last;
        } else {
          expect(m.afloat[_cell(p)], isFalse, reason: 'walks no water');
        }
        last = _cell(p);
      });
      expect(boardedFrom, c.near, reason: 'water to column $to');
      expect(_cell(p), _at(16, 5));
      expect(c.at, 1);
      expect(c.heading, 0);
    }
  });

  test('a raft takes as many as it seats, and one more waits for it to '
      'come back', () {
    final (:m, :c) = _strait(10, 11);
    final t = _bound(Ferry.seats + 1, 8.5, 16);
    int? left;
    _run(m, c, t, 600, (_) {
      if (left == null && c.heading != 0) left = c.riders.length;
      expect(c.riders.length, lessThanOrEqualTo(Ferry.seats));
    });
    expect(left, Ferry.seats);
    for (final p in t.people) {
      expect(_cell(p), _at(16, 5), reason: '${p.name} is over');
    }
  });

  test('a raft with one on goes once no one more got on for a while', () {
    final (:m, :c) = _strait(10, 10);
    final t = _bound(1, 8.8, 16);
    int? boarded, left;
    _run(m, c, t, 40, (k) {
      if (boarded == null && c.riders.isNotEmpty) boarded = k;
      if (left == null && c.heading != 0) left = k;
    });
    expect(boarded, isNotNull);
    expect(left! - boarded!, (Ferry.boardSeconds / Nature.stepSeconds).ceil());
  });

  test('an empty raft goes over for one waiting at the far landing', () {
    final (:m, :c) = _strait(10, 11);
    final t = _bound(1, 13.5, 3);
    final p = t.people.single;
    var empty = false;
    _run(m, c, t, 400, (_) {
      if (c.heading == 1 && c.riders.isEmpty) empty = true;
    });
    expect(empty, isTrue, reason: 'it went over empty');
    expect(_cell(p), _at(3, 5));
    expect(c.at, 0);
  });

  test('over one cell a raft goes half a cell, over two a cell and a half', () {
    for (final (to, run) in [(10, 0.5), (11, 1.5)]) {
      final (:m, :c) = _strait(10, to);
      expect(c.run(m.size), run);
      // Against the bank of the near landing, then of the far.
      expect(c.middle(m.size).$1, 10 + Ferry.length / 2);
      expect(c.middle(m.size, on: 1).$1, to + 1 - Ferry.length / 2);
    }
  });

  test('a goal on the water of a raft is given up, not walked to', () {
    final (:m, :c) = _strait(10, 11);
    final t = _bound(1, 8.5, 3);
    final p = t.people.single
      ..tx = 10.5
      ..task = Task.gather;
    _run(m, c, t, 60, (_) {
      expect(m.afloat[_cell(p)], isFalse);
      expect(c.queue, isEmpty);
    });
    expect(m.afloat[p.ty.floor() * _size + p.tx.floor()], isFalse);
  });

  test('one not bound over walks by the landing and waits for no raft', () {
    final (:m, :c) = _strait(10, 11);
    final t = _bound(1, 9.5, 9, toY: 12);
    _run(m, c, t, 120, (_) => expect(c.queue, isEmpty));
    expect(_cell(t.people.single), _at(9, 12));
  });

  test('one beside the water of a raft goes round to its landing and '
      'rides', () {
    final (:m, :c) = _strait(10, 12, dry: {_at(10, 4), _at(11, 4)});
    final t = _bound(1, 10.5, 16, y: 4.5);
    final p = t.people.single;
    var rode = false;
    _run(m, c, t, 400, (_) {
      if (c.riders.contains(p.id)) {
        rode = true;
      } else {
        expect(m.afloat[_cell(p)], isFalse, reason: 'walks no water');
      }
    });
    expect(rode, isTrue);
    expect(_cell(p), _at(16, 5));
  });

  test('a rider who dies is gone from the raft, the rest go over', () {
    final (:m, :c) = _strait(10, 11);
    final t = _bound(2, 8.5, 16);
    var died = false;
    _run(m, c, t, 400, (_) {
      if (!died && c.heading != 0 && c.riders.length == 2) {
        t.people.removeWhere((p) => p.id == c.riders.first);
        died = true;
      }
    });
    expect(died, isTrue);
    expect(c.riders, isEmpty);
    expect(_cell(t.people.single), _at(16, 5));
  });

  test('a raft tied in the step is not walked: one stands at its landing '
      'till it is a ferry', () {
    final (:m, :c) = _strait(10, 11);
    final t = _bound(1, 8.9, 16);
    final p = t.people.single;
    for (var k = 0; k < 10; k++) {
      walkPeople(
        t,
        m,
        Nature.stepSeconds,
        WorldRandom(1),
        ferrying: Ferrying(const [], _size),
      );
      expect(_cell(p), c.near);
    }
  });

  test('a raft is written with its riders and queue and read back', () {
    final c = Ferry(
      near: 3,
      far: 6,
      tribe: 2,
      ready: true,
      year: 9,
      at: 0.5,
      heading: -1,
      idle: 0.25,
      riders: [4, 5],
      queue: [(id: 7, far: true)],
    );
    final back = Ferry.fromJson(c.toJson())!;
    expect(back.at, 0.5);
    expect(back.was, 0.5);
    expect(back.heading, -1);
    expect(back.idle, 0.25);
    expect(back.riders, [4, 5]);
    expect(back.queue, [(id: 7, far: true)]);
  });

  test('a raft written before rafts went over lies empty by its near '
      'landing', () {
    final json = {'near': 3, 'far': 6, 'tribe': 2, 'ready': true, 'year': 9};
    final c = Ferry.fromJson(json)!;
    expect(c.at, 0);
    expect(c.heading, 0);
    expect(c.riders, isEmpty);
    expect(c.queue, isEmpty);
    expect(c.toJson(), json);
  });

  test('a tribe waits for the trips of a raft past the walk over its water, '
      'one alone not', () {
    expect(People.ferryWait(1, 1), 0);
    expect(People.ferryWait(Ferry.seats, 2), 0);
    // Four trips there and back of 1.5 cells and a step each way, and
    // lying by the landing, less 4 s of the walk over two cells.
    expect(People.ferryWait(40, 2), closeTo(11.7, 1e-9));
  });

  test('a tribe takes food for the way over a raft and the wait for its '
      'trips, and it lasts the way wherever the raft lies', () {
    for (final n in [1, Ferry.seats + 1, 40, 60]) {
      for (final far in [false, true]) {
        final (:m, :c) = _strait(10, 11);
        if (far) c.at = 1;
        final t = _bound(n, 7.5, 16);
        final from = _at(7, 5);
        final walk = m.waysTo(from)[t.camp] / Person.speed;
        final want = People.packFor(t, m, from, t.camp);
        expect(want, walk + People.ferryWait(n, 2));
        var steps = 0;
        _run(m, c, t, 900, (k) {
          if (t.people.any((p) => p.task == Task.move)) steps = k + 1;
        });
        final took = steps * Nature.stepSeconds;
        final why = '$n, the raft by the ${far ? 'far' : 'near'} landing';
        expect(t.people.every((p) => p.task != Task.move), isTrue, reason: why);
        if (n == 40) expect(took, greaterThan(walk), reason: why);
        // Counted by whole steps.
        expect(
          took,
          lessThanOrEqualTo(want + Nature.stepSeconds),
          reason: why,
        );
      }
    }
  });

  test('a tribe whose way crosses no raft takes food for the walk', () {
    final (:m, c: _) = _strait(10, 11);
    final t = _bound(40, 2.5, 7);
    final from = _at(2, 5);
    expect(
      People.packFor(t, m, from, t.camp),
      m.waysTo(from)[t.camp] / Person.speed,
    );
  });
}
