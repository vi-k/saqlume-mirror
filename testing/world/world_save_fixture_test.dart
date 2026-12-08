import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// A world saved by this version of the game, checked in so that a change
/// of the save's format fails here and not in the owner's app: the
/// broadleaf forest of seed 3 on the old map of 52 cells, a year into its
/// life, with a field people took and a fire burning. Should the format
/// change on purpose, `fromJson` reads the old one too, or the change
/// says how the old one is read and this fixture is written anew.
const _fixture = 'testing/world/fixtures/world-52.json.gz';

/// The fixture as JSON, fresh on every call.
Map<String, Object?> _saved() =>
    jsonDecode(utf8.decode(gzip.decode(File(_fixture).readAsBytesSync())))
        as Map<String, Object?>;

/// [w] stepped [ticks] ticks on.
World _on(World w, int ticks) {
  for (var i = 0; i < ticks; i++) {
    w.step();
  }
  return w;
}

/// What part 1 of the world keeps of [json]: everything but its nature
/// and its random, which growing nature anew draws on.
List<String> _partOne(Map<String, Object?> json) => [
  for (final key in ['conditions', 'seed', 'land', 'chronicle'])
    jsonEncode(json[key]),
  '${json['tick']}',
];

void main() {
  test('a saved world reads, lives a year and is written back', () {
    final json = _saved();
    final w = World.fromJson(json);
    expect(w.natureRegrown, isFalse, reason: 'the nature must read as saved');
    expect(w.land.size, 52);
    expect(w.phase, WorldPhase.life);
    expect(w.nature.wildlife.all, isNotEmpty);
    expect(w.nature.fire.burning, isTrue);
    expect(w.holds, hasLength(1));
    expect(_partOne(w.toJson()), _partOne(json));
    expect(w.toJson()['random'], json['random']);
    expect(jsonEncode(w.toJson()['nature']), jsonEncode(json['nature']));

    final year = w.year!;
    _on(w, World.ticksPerYear);
    expect(w.year, year + 1);
    final written = jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>;
    final back = World.fromJson(written);
    expect(back.natureRegrown, isFalse);
    expect(jsonEncode(back.toJson()), jsonEncode(written));
  });

  group('a saved world whose nature cannot be read', () {
    final breaks = <String, void Function(Map<String, Object?> nature)>{
      'an unknown species': (n) {
        final all = (n['wildlife']! as Map<String, Object?>)['all']!;
        ((all as List<Object?>).first! as Map<String, Object?>)['species'] =
            'unicorn';
      },
      'an unknown tree': (n) {
        final trees = (n['forest']! as Map<String, Object?>)['tree']!;
        final list = trees as List<Object?>;
        list[list.indexWhere((t) => t != null)] = 'baobabOak';
      },
      'a missing key': (n) => n.remove('arrived'),
      'a missing part': (n) => n.remove('fire'),
      'not a map': (n) => n['forest'] = 'forest',
    };
    for (final MapEntry(key: name, value: breakIt) in breaks.entries) {
      test('keeps its land, chronicle and tick: $name', () {
        final json = _saved();
        breakIt(json['nature']! as Map<String, Object?>);
        final w = World.fromJson(json);
        expect(w.natureRegrown, isTrue);
        expect(_partOne(w.toJson()), _partOne(json));
        expect(w.holds, json['holds']);

        // Grown anew as for a world saved before nature: the start forest
        // from the saved random, the animals on the next step.
        final random = WorldRandom.fromState(json['random']! as int);
        final start = Nature.start(w.land, w.conditions, random);
        expect(
          jsonEncode(w.nature.forest.toJson()),
          jsonEncode(start.forest.toJson()),
        );
        expect(w.nature.wildlife.all, isEmpty);
        expect(w.nature.fire.burning, isFalse);
        do {
          w.step();
        } while (w.stepFraction != 0);
        expect(w.nature.wildlife.all, isNotEmpty);
        _on(w, World.ticksPerYear);
        final back = World.fromJson(
          jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>,
        );
        expect(back.natureRegrown, isFalse);
      });
    }
  });

  group('an old save without people', () {
    test('keeps its nature and gets people in their year', () {
      final json = _saved();
      expect(json.containsKey('people'), isFalse);
      final w = World.fromJson(json);
      expect(w.natureRegrown, isFalse);
      expect(jsonEncode(w.nature.toJson()), jsonEncode(json['nature']));
      expect(w.people.comings, 0);
      expect(w.toJson().containsKey('people'), isFalse);
      final year = w.year!;
      if (year >= People.arriveYear) {
        do {
          w.step();
        } while (w.stepFraction != 0);
        expect(w.people.tribe, isNotNull);
        return;
      }
      while (w.people.tribe == null) {
        w.step();
        if (w.people.tribe == null) {
          expect(w.year, lessThan(People.arriveYear));
        }
      }
      expect(w.year, People.arriveYear);
      expect(w.people.tribe!.people.length, inInclusiveRange(6, 8));
      expect(w.toJson().containsKey('people'), isTrue);
    });

    test('lived past their year gets them on its first step', () {
      final json = _saved();
      // The same world, its life's ticks moved on by whole years.
      json['tick'] =
          (json['tick']! as int) + People.arriveYear * World.ticksPerYear;
      final w = World.fromJson(json);
      expect(w.natureRegrown, isFalse);
      expect(w.year, greaterThanOrEqualTo(People.arriveYear));
      expect(w.people.tribe, isNull);
      do {
        w.step();
      } while (w.stepFraction != 0);
      expect(w.people.tribe, isNotNull);
      expect(
        w.chronicle.entries
            .where((e) => e.event == ChronicleEvent.peopleCame)
            .length,
        1,
      );
    });

    test('whose people cannot be read starts them anew, its nature kept', () {
      final json = _saved();
      json['people'] = {'random': 'not a number'};
      final w = World.fromJson(json);
      expect(w.natureRegrown, isFalse);
      expect(jsonEncode(w.nature.toJson()), jsonEncode(json['nature']));
      expect(w.people.comings, 0);
      expect(w.people.tribe, isNull);
      expect(w.toJson()['random'], json['random']);
    });
  });

  test('a hold naming a cell off the map is dropped, the others kept', () {
    for (final bad in [-1, 52 * 52]) {
      final json = _saved();
      final good = json['holds']! as List<Object?>;
      expect(good, isNotEmpty);
      json['holds'] = [
        ...good,
        [0, bad],
      ];
      final w = World.fromJson(json);
      expect(w.natureRegrown, isFalse);
      expect(w.holds, good, reason: '$bad');
      expect(w.leave(), good.last);
    }
  });
}
