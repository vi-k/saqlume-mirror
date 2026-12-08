import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature_specs.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';

/// The animals of one preset as the presets record
/// `2026-10-26-world-presets-design.md` counts them: grazers per 1000
/// cells of their land (small ones at the record's own number), grazers
/// along the bank, hunters one to so many grazers, hunters one to so many
/// cells of river (the crocodile), and hunters the record counts per 1000
/// cells instead (the sable).
typedef _Record = ({
  Map<Species, double> dens,
  Map<Species, int> bank,
  Map<Species, int> river,
  Map<Species, double> ratio,
  Map<Species, double> startDens,
});

_Record _r({
  Map<Species, double> dens = const {},
  Map<Species, int> bank = const {},
  Map<Species, int> river = const {},
  Map<Species, double> ratio = const {},
  Map<Species, double> startDens = const {},
}) =>
    (dens: dens, bank: bank, river: river, ratio: ratio, startDens: startDens);

final _record = <Preset, _Record>{
  Preset.taiga: _r(
    dens: {
      Species.moose: 4,
      Species.roeDeer: 3,
      Species.reindeer: 2,
      Species.boar: 3,
      Species.mountainHare: 12,
      Species.squirrel: 10,
    },
    bank: {Species.beaver: 12},
    ratio: {
      Species.brownBear: 15,
      Species.wolf: 8,
      Species.fox: 10,
      Species.lynx: 25,
      Species.wolverine: 40,
      Species.tiger: 60,
    },
    startDens: {Species.sable: 3},
  ),
  Preset.jungle: _r(
    dens: {
      Species.boar: 4,
      Species.sambar: 3,
      Species.tapir: 2,
      Species.monkey: 8,
      Species.elephant: 0.5,
      Species.rhinoceros: 0.3,
    },
    river: {Species.crocodile: 30},
    ratio: {Species.tiger: 25, Species.leopard: 20, Species.slothBear: 30},
  ),
  Preset.highlands: _r(
    dens: {
      Species.ibex: 6,
      Species.argali: 5,
      Species.yak: 3,
      Species.marmot: 10,
      Species.tolaiHare: 4,
    },
    ratio: {
      Species.snowLeopard: 20,
      Species.wolf: 12,
      Species.brownBear: 25,
      Species.fox: 15,
    },
  ),
  Preset.midlands: _r(
    dens: {
      Species.redDeer: 6,
      Species.roeDeer: 5,
      Species.boar: 5,
      Species.mouflon: 2,
      Species.aurochs: 2,
      Species.brownHare: 8,
      Species.squirrel: 6,
    },
    ratio: {
      Species.brownBear: 15,
      Species.wolf: 10,
      Species.fox: 10,
      Species.lynx: 25,
    },
  ),
  Preset.steppe: _r(
    dens: {
      Species.wildHorse: 8,
      Species.aurochs: 4,
      Species.saiga: 10,
      Species.marmot: 6,
      Species.brownHare: 10,
    },
    ratio: {Species.wolf: 15, Species.corsac: 12, Species.cheetah: 50},
  ),
  Preset.desert: _r(
    dens: {
      Species.camel: 2,
      Species.gazelle: 3,
      Species.wildAss: 2,
      Species.tolaiHare: 3,
      Species.ibex: 2,
    },
    ratio: {
      Species.jackal: 10,
      Species.fennec: 10,
      Species.cheetah: 25,
      Species.hyena: 30,
    },
  ),
  Preset.lakeland: _r(
    dens: {
      Species.moose: 3,
      Species.redDeer: 3,
      Species.roeDeer: 2,
      Species.mountainHare: 8,
    },
    bank: {Species.beaver: 12, Species.otter: 15},
    ratio: {
      Species.brownBear: 15,
      Species.wolf: 10,
      Species.fox: 10,
      Species.lynx: 25,
    },
  ),
  Preset.tundra: _r(
    dens: {Species.reindeer: 10, Species.muskOx: 2, Species.mountainHare: 5},
    bank: {Species.seal: 12, Species.walrus: 30},
    ratio: {
      Species.wolf: 15,
      Species.arcticFox: 8,
      Species.wolverine: 40,
      Species.brownBear: 30,
      Species.polarBear: 10,
    },
  ),
  Preset.broadleaf: _r(
    dens: {
      Species.redDeer: 6,
      Species.roeDeer: 6,
      Species.boar: 6,
      Species.bison: 3,
      Species.aurochs: 2,
      Species.brownHare: 10,
      Species.squirrel: 8,
    },
    bank: {Species.beaver: 12},
    ratio: {
      Species.wolf: 10,
      Species.fox: 10,
      Species.brownBear: 20,
      Species.lynx: 25,
    },
  ),
  Preset.savanna: _r(
    dens: {
      Species.antelope: 12,
      Species.zebra: 8,
      Species.buffalo: 4,
      Species.warthog: 4,
      Species.giraffe: 2,
      Species.capeHare: 4,
      Species.elephant: 1,
      Species.rhinoceros: 0.5,
    },
    bank: {Species.hippopotamus: 20},
    river: {Species.crocodile: 30},
    ratio: {
      Species.lion: 25,
      Species.hyena: 20,
      Species.jackal: 20,
      Species.leopard: 30,
      Species.cheetah: 40,
    },
  ),
  Preset.marsh: _r(
    dens: {Species.boar: 4, Species.moose: 3, Species.mountainHare: 5},
    bank: {Species.beaver: 12, Species.otter: 15},
    ratio: {
      Species.wolf: 12,
      Species.fox: 12,
      Species.brownBear: 20,
      Species.lynx: 30,
    },
  ),
  Preset.archipelago: _r(
    dens: {
      Species.ibex: 4,
      Species.mouflon: 2,
      Species.boar: 2,
      Species.rabbit: 8,
    },
    bank: {Species.seal: 10},
    ratio: {Species.fox: 15},
  ),
  Preset.drySubtropics: _r(
    dens: {
      Species.ibex: 6,
      Species.mouflon: 6,
      Species.fallowDeer: 3,
      Species.boar: 3,
      Species.wildAss: 2,
      Species.rabbit: 10,
      Species.brownHare: 4,
    },
    ratio: {
      Species.wolf: 12,
      Species.fox: 12,
      Species.jackal: 20,
      Species.lynx: 30,
      Species.brownBear: 30,
      Species.leopard: 40,
      Species.lion: 50,
    },
  ),
  Preset.delta: _r(
    dens: {
      Species.buffalo: 3,
      Species.antelope: 4,
      Species.boar: 3,
      Species.wildAss: 2,
      Species.capeHare: 3,
    },
    bank: {Species.hippopotamus: 20, Species.otter: 15},
    river: {Species.crocodile: 30},
    ratio: {Species.jackal: 15, Species.tiger: 30, Species.lion: 40},
  ),
  Preset.volcanicIsland: _r(
    dens: {Species.boar: 4, Species.sambar: 2},
    ratio: {Species.monitorLizard: 20},
  ),
};

/// Where the sketch rounded a small grazer's 2.5 times to a whole number.
final _sketchRounds = <(Preset, Species), double>{
  (Preset.desert, Species.tolaiHare): 8,
  (Preset.tundra, Species.mountainHare): 12,
};

/// Hunters the acceptance tuned off the record and the sketch, one to so
/// many grazers, by the rulings in
/// `docs/records/2026-10-27-world-nature-report.md`. R36: the game's
/// tundra feeds fewer hares than the sketch's, and at one to eight the
/// arctic fox stood at the edge of ten and died out.
final _tunedRatios = <(Preset, Species), double>{
  (Preset.tundra, Species.arcticFox): 5.5,
};

/// Hunters counted on some of the grazers only: the polar bear on the
/// seals, as the sketch has it; and off the record the lakeland wolf,
/// which at one to ten of all of them, otters of the many banks too,
/// starved nine times in 500 years (the lakeland wolf in «Подстройки
/// пресетов» of `docs/records/2026-10-27-world-nature-report.md`).
final _tunedRatioOf = <(Preset, Species), List<Species>>{
  (Preset.tundra, Species.polarBear): [Species.seal],
  (Preset.lakeland, Species.wolf): [
    Species.moose,
    Species.redDeer,
    Species.roeDeer,
    Species.beaver,
    Species.mountainHare,
  ],
};

/// The grass and the share of lasting meadow of the presets the sketch
/// has not, the guesses of the plan the acceptance kept; the marsh's
/// meadow tuned from 0.25 (R39 in
/// `docs/records/2026-10-27-world-nature-report.md`).
const _newPresetGround = <Preset, ({double grass, double open})>{
  Preset.jungle: (grass: 1, open: 0.03),
  Preset.highlands: (grass: 0.7, open: 0.35),
  Preset.midlands: (grass: 1, open: 0.15),
  Preset.lakeland: (grass: 0.9, open: 0.2),
  Preset.savanna: (grass: 0.9, open: 0.6),
  Preset.marsh: (grass: 1, open: 0.3),
  Preset.drySubtropics: (grass: 0.7, open: 0.35),
  Preset.delta: (grass: 1, open: 0.5),
  Preset.volcanicIsland: (grass: 0.9, open: 0.15),
};

/// Grazers the acceptance kept off islets the sketch let them live on, by
/// the rulings in `docs/records/2026-10-27-world-nature-report.md`: the
/// fewest cells of their piece. R44:
/// the archipelago's rabbits with all more held ten on an islet and died
/// out there, 21 % off their number on six worlds.
final _tunedIslands = <(Preset, Species), int>{
  (Preset.archipelago, Species.rabbit): 130,
};

/// The sketch's names of its animals.
const _sketchNames = {
  'deer': Species.redDeer,
  'roe': Species.roeDeer,
  'boar': Species.boar,
  'bison': Species.bison,
  'aurochs': Species.aurochs,
  'moose': Species.moose,
  'reindeer': Species.reindeer,
  'muskox': Species.muskOx,
  'horse': Species.wildHorse,
  'saiga': Species.saiga,
  'camel': Species.camel,
  'gazelle': Species.gazelle,
  'ass': Species.wildAss,
  'ibex': Species.ibex,
  'mouflon': Species.mouflon,
  'hare': Species.brownHare,
  'whare': Species.mountainHare,
  'tolai': Species.tolaiHare,
  'rabbit': Species.rabbit,
  'marmot': Species.marmot,
  'squirrel': Species.squirrel,
  'beaver': Species.beaver,
  'seal': Species.seal,
  'wolf': Species.wolf,
  'fox': Species.fox,
  'korsak': Species.corsac,
  'fennec': Species.fennec,
  'jackal': Species.jackal,
  'arcfox': Species.arcticFox,
  'wolverine': Species.wolverine,
  'cheetah': Species.cheetah,
  'hyena': Species.hyena,
  'bear': Species.brownBear,
  'pbear': Species.polarBear,
  'lynx': Species.lynx,
  'tiger': Species.tiger,
};

/// The sketch's names of its trees.
const _sketchTrees = {
  'oak': Tree.oak,
  'lime': Tree.linden,
  'beech': Tree.beech,
  'apple': Tree.wildApple,
  'hazel': Tree.hazel,
  'alder': Tree.alder,
  'spruce': Tree.spruce,
  'pine': Tree.pine,
  'larch': Tree.larch,
  'birch': Tree.birch,
  'willow': Tree.willow,
  'date': Tree.datePalm,
  'coconut': Tree.coconutPalm,
  'acacia': Tree.acacia,
  'fig': Tree.fig,
  'olive': Tree.olive,
  'cypress': Tree.cypress,
  'dbirch': Tree.dwarfBirch,
  'shrub': Tree.shrub,
};

const _sketchPath =
    'docs/records/assets/2026-10-27-nature-sketch/'
    '2026-10-26-nature-sketch.html';

/// The object literal `const <name> = {...};` of the sketch, read as JSON.
Map<String, dynamic> _sketchObject(String name) {
  final source = File(_sketchPath).readAsStringSync();
  final head = 'const $name = ';
  final start = source.indexOf(head);
  expect(start, greaterThanOrEqualTo(0), reason: name);
  final end = source.indexOf('\n};', start);
  expect(end, greaterThan(start), reason: '$name has no end');
  var text = source.substring(start + head.length, end + 2);
  text = text.replaceAll(RegExp(r'//[^\n]*'), '');
  text = text.replaceAllMapped(
    RegExp(r'([{,\s])([A-Za-z_]\w*)\s*:'),
    (m) => '${m[1]}"${m[2]}":',
  );
  text = text.replaceAll("'", '"');
  text = text.replaceAllMapped(RegExp(r',(\s*[}\]])'), (m) => m[1]!);
  return jsonDecode(text) as Map<String, dynamic>;
}

double _d(Object? v) => (v as num).toDouble();

Map<Habitat, double>? _fit(Object? v) => v == null
    ? null
    : {
        for (final e in (v as Map<String, dynamic>).entries)
          Habitat.values.byName(e.key): _d(e.value),
      };

bool _flag(Species s, String name) => switch (name) {
  'stay' => s.stay,
  'dry' => s.dry,
  'seldom' => s.seldom,
  'trees' => s.trees,
  'solo' => s.solo,
  'apart' => s.apart,
  'stalk' => s.stalk,
  'mice' => s.mice,
  'forage' => s.forage,
  _ => throw ArgumentError(name),
};

Set<Species> _animalsOf(NatureSpec n) => {...n.grazers.keys, ...n.hunters.keys};

void main() {
  test('every preset has its nature', () {
    expect(natureSpecs.keys.toSet(), Preset.values.toSet());
  });

  test('the animals of each preset are those of the presets record', () {
    for (final MapEntry(key: p, value: r) in _record.entries) {
      expect(_animalsOf(natureSpecs[p]!), {
        ...r.dens.keys,
        ...r.bank.keys,
        ...r.river.keys,
        ...r.ratio.keys,
        ...r.startDens.keys,
      }, reason: p.name);
    }
  });

  test('every species lives in some preset', () {
    final used = {for (final n in natureSpecs.values) ..._animalsOf(n)};
    expect(used, Species.values.toSet());
  });

  test('grazers live as thick as the record says, small ones 2.5 times', () {
    for (final MapEntry(key: p, value: r) in _record.entries) {
      final grazers = natureSpecs[p]!.grazers;
      for (final MapEntry(key: s, value: n) in r.dens.entries) {
        final g = grazers[s]!;
        final want = _sketchRounds[(p, s)] ?? (s.stay ? n * 2.5 : n);
        expect(g.dens, want, reason: '${p.name} ${s.name}');
        expect(g.bank, isNull);
      }
      for (final MapEntry(key: s, value: n) in r.bank.entries) {
        final g = grazers[s]!;
        expect(g.bank, n, reason: '${p.name} ${s.name}');
        expect(g.bankOn, switch (s) {
          Species.seal || Species.walrus => Bank.sea,
          _ => Bank.fresh,
        }, reason: '${p.name} ${s.name}');
        expect(g.dens, isNull);
      }
    }
  });

  test('hunters come one to so many grazers as the record says', () {
    for (final MapEntry(key: p, value: r) in _record.entries) {
      final nature = natureSpecs[p]!;
      for (final MapEntry(key: s, value: n) in r.ratio.entries) {
        final h = nature.hunters[s]!;
        expect(
          h.ratio,
          _tunedRatios[(p, s)] ?? n,
          reason: '${p.name} ${s.name}',
        );
        expect(h.perRiver, isNull, reason: '${p.name} ${s.name}');
        if (!r.startDens.containsKey(s)) {
          expect(
            h.ratioOf,
            _tunedRatioOf[(p, s)],
            reason: '${p.name} ${s.name}',
          );
        }
      }
      for (final MapEntry(key: s, value: n) in r.river.entries) {
        final h = nature.hunters[s]!;
        expect(h.perRiver, n, reason: '${p.name} ${s.name}');
        expect(h.ratio, isNull, reason: '${p.name} ${s.name}');
        expect(h.ratioOf, isNull, reason: '${p.name} ${s.name}');
      }
      // A hunter the record counts per 1000 cells comes at that number on
      // the start: its prey counted as hunters count it, small ones at the
      // record's own number.
      for (final MapEntry(key: s, value: n) in r.startDens.entries) {
        final h = nature.hunters[s]!;
        expect(h.ratioOf, isNotNull, reason: s.name);
        final prey = h.ratioOf!.fold(0.0, (sum, q) {
          final dens = nature.grazers[q]!.dens!;
          return sum + (q.stay ? dens / 2.5 : dens);
        });
        expect(prey / h.ratio!, closeTo(n, 0.1), reason: s.name);
      }
    }
  });

  test('grazers do not hunt and hunters do', () {
    for (final MapEntry(key: p, value: n) in natureSpecs.entries) {
      for (final s in n.grazers.keys) {
        expect(s.hunter, isFalse, reason: '${p.name} ${s.name}');
      }
      for (final s in n.hunters.keys) {
        expect(s.hunter, isTrue, reason: '${p.name} ${s.name}');
      }
    }
  });

  test('every hunter has prey worth at least 0.5 in its own preset', () {
    for (final MapEntry(key: p, value: n) in natureSpecs.entries) {
      final here = _animalsOf(n);
      for (final s in here.where((s) => s.hunter)) {
        expect(
          s.prey.entries.any((e) => e.value >= 0.5 && here.contains(e.key)),
          isTrue,
          reason: '${p.name} ${s.name}',
        );
      }
    }
  });

  test('every species moves and lives', () {
    for (final s in Species.values) {
      expect(s.speed, greaterThan(0), reason: s.name);
      expect(s.life, greaterThanOrEqualTo(4), reason: s.name);
      expect(s.group.$1, lessThanOrEqualTo(s.group.$2), reason: s.name);
      expect(s.group.$1, greaterThanOrEqualTo(1), reason: s.name);
      expect(s.fit.values.any((f) => f >= 0.6), isTrue, reason: s.name);
      expect(s.prey.keys.where((q) => q.hunter), isEmpty, reason: s.name);
    }
  });

  test('every tree lives longer than it takes to grow', () {
    for (final t in Tree.values) {
      expect(
        t.lifeYears,
        greaterThanOrEqualTo(2 * t.growYears),
        reason: t.name,
      );
    }
  });

  test('the trees of the sketch live as long as in the sketch', () {
    final all = _sketchObject('TREE_ALL');
    for (final MapEntry(key: name, value: t) in _sketchTrees.entries) {
      expect(t.lifeYears, (all[name] as Map)['old'], reason: name);
    }
  });

  test('lightning strikes as often as the plan says', () {
    const years = {
      Preset.taiga: 150,
      Preset.steppe: 150,
      Preset.broadleaf: 500,
      Preset.midlands: 500,
      Preset.marsh: 500,
      Preset.jungle: 500,
      Preset.tundra: 500,
      Preset.volcanicIsland: 200,
    };
    for (final MapEntry(key: p, value: n) in natureSpecs.entries) {
      expect(n.lightningYears, years[p] ?? 300, reason: p.name);
    }
  });

  test('the presets the sketch has not keep their grass and meadow', () {
    for (final MapEntry(key: p, value: g) in _newPresetGround.entries) {
      expect(natureSpecs[p]!.grass, g.grass, reason: p.name);
      expect(natureSpecs[p]!.open, g.open, reason: p.name);
    }
  });

  test('the crocodile breeds at 0.8 a year, as the acceptance tuned it', () {
    // 0.15 left the rivers short of crocodiles for decades, 25 % off
    // their number in the delta; 0.8, 8 % (the crocodile in «Подстройки
    // пресетов» of `docs/records/2026-10-27-world-nature-report.md`).
    expect(Species.crocodile.r, 0.8);
  });

  test("the sketch's six presets keep the sketch's numbers", () {
    final all = _sketchObject('ALL');
    final presets = _sketchObject('PRESETS');
    expect(
      all.keys.toSet(),
      _sketchNames.keys.toSet(),
      reason: "the sketch's animals",
    );

    // Every animal of the sketch keeps the sketch's fields.
    for (final MapEntry(key: name, value: s) in _sketchNames.entries) {
      final o = all[name] as Map<String, dynamic>;
      expect(s.speed, _d(o['speed']), reason: name);
      expect(s.life, _d(o['life']), reason: name);
      expect(s.meat, _d(o['meat'] ?? 0), reason: name);
      expect(s.r, _d(o['r']), reason: name);
      expect(s.browse, _d(o['browse'] ?? 0), reason: name);
      expect(s.ground, o['ground'] ?? 0, reason: name);
      final group = o['group'] as List;
      expect(s.group, (group[0], group[1]), reason: name);
      final swim = o['swim'];
      expect(s.swim, swim == true ? 3 : swim ?? 0, reason: name);
      expect(s.fit, _fit(o['fit']), reason: name);
      for (final f in [
        'stay',
        'dry',
        'seldom',
        'trees',
        'solo',
        'apart',
        'stalk',
        'mice',
        'forage',
      ]) {
        expect(_flag(s, f), o[f] == true, reason: '$name $f');
      }
      expect(s.scavenger, isFalse, reason: name);
      expect(s.hunter, o['pred'] == true, reason: name);
      // The sketch's prey, each at its worth; more prey only of animals
      // the sketch's presets do not have, checked below per preset.
      final prey = (o['prey'] ?? <String, dynamic>{}) as Map<String, dynamic>;
      for (final MapEntry(key: q, value: v) in prey.entries) {
        expect(s.prey[_sketchNames[q]!], _d(v), reason: '$name $q');
      }
      final look = s.look;
      final color = o['color'] as String;
      expect(
        look.color,
        0xFF000000 | int.parse(color.substring(1), radix: 16),
        reason: name,
      );
      expect(look.len, _d(o['len']), reason: name);
      expect(look.h, _d(o['h']), reason: name);
      expect(look.leg, _d(o['leg']), reason: name);
      expect(look.antler, o['antler'] == true, reason: name);
      expect(look.horns, o['horns'] == true, reason: name);
      expect(look.tail, o['tail'] == true, reason: name);
    }

    for (final MapEntry(key: id, value: v) in presets.entries) {
      final o = v as Map<String, dynamic>;
      final nature = natureSpecs[Preset.values.byName(id)]!;
      final land = o['land'] as Map<String, dynamic>;
      expect(nature.grass, _d(land['grass']), reason: id);
      expect(nature.open, _d(land['open']), reason: id);

      final herb = o['herb'] as Map<String, dynamic>;
      for (final MapEntry(key: name, value: v) in herb.entries) {
        final sp = v as Map<String, dynamic>, base = all[name] as Map;
        final g = nature.grazers[_sketchNames[name]!]!;
        final why = '$id $name';
        final dens = sp['dens'] ?? base['dens'];
        expect(g.dens, dens == null ? null : _d(dens), reason: why);
        expect(g.bank, sp['bank'] ?? base['bank'], reason: why);
        final on = base['bankOn'];
        expect(
          g.bankOn,
          on == null ? null : [Bank.fresh, Bank.sea][on - 1],
          reason: why,
        );
        expect(g.fit, _fit(sp['fit']), reason: why);
        final island =
            _tunedIslands[(Preset.values.byName(id), _sketchNames[name]!)];
        expect(g.island, island ?? sp['island'], reason: why);
        expect(g.largest, sp['largest'] == true, reason: why);
      }

      final pred = o['pred'] as Map<String, dynamic>;
      for (final MapEntry(key: name, value: v) in pred.entries) {
        final sp = v is num ? {'ratio': v} : v as Map<String, dynamic>;
        final base = all[name] as Map;
        final kind = _sketchNames[name]!;
        final h = nature.hunters[kind]!;
        final why = '$id $name';
        final tuned = _tunedRatios[(Preset.values.byName(id), kind)];
        expect(h.ratio, tuned ?? _d(sp['ratio']), reason: why);
        expect(h.fit, _fit(sp['fit']), reason: why);
        expect(h.largest, sp['largest'] == true, reason: why);
        final of = (sp['ratioOf'] ?? base['ratioOf']) as List?;
        expect(
          h.ratioOf,
          of?.map((q) => _sketchNames[q]!).toList(),
          reason: why,
        );
      }

      // In the sketch's presets a hunter hunts exactly what it did there.
      final here = _animalsOf(nature);
      for (final s in here.where((s) => s.hunter)) {
        final name = _sketchNames.entries
            .where((e) => e.value == s)
            .map((e) => e.key)
            .firstOrNull;
        if (name == null) continue;
        final prey = ((all[name] as Map)['prey'] as Map).map(
          (q, v) => MapEntry(_sketchNames[q]!, _d(v)),
        );
        expect(
          {
            for (final e in s.prey.entries)
              if (here.contains(e.key)) e.key: e.value,
          },
          {
            for (final e in prey.entries)
              if (here.contains(e.key)) e.key: e.value,
          },
          reason: '$id ${s.name}',
        );
      }
    }
  });
}
