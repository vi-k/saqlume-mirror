/// The kind of ground an animal finds on a cell, as nature sees it.
///
/// A cell is one of [meadow], [edge], [forest], [grove], [rock] and [sand];
/// besides that it may lie by the water ([shore]: within two cells of it)
/// and by the sea ([coast]: next to it).
enum Habitat {
  /// Open grass.
  meadow,

  /// A grown tree with open land on at least three of its eight sides.
  edge,

  /// A grown tree inside the wood.
  forest,

  /// A grown tree that bears fruit.
  grove,

  /// Bare rock.
  rock,

  /// Sand.
  sand,

  /// Land within two cells of water; with a tree it counts whole, bare
  /// at 0.4.
  shore,

  /// Land next to the sea.
  coast,
}

/// How an animal is drawn: its colour and its size in the sketch's units.
final class SpeciesLook {
  const SpeciesLook(
    this.color, {
    required this.len,
    required this.h,
    required this.leg,
    this.antler = false,
    this.horns = false,
    this.tail = false,
  });

  /// The colour of the body, ARGB.
  final int color;

  /// Length of the body.
  final double len;

  /// Height of the body.
  final double h;

  /// Length of the legs.
  final double leg;

  /// Antlers, drawn on grown animals only.
  final bool antler;

  /// Horns.
  final bool horns;

  /// A tail.
  final bool tail;
}

/// Every animal the presets keep, with what it is, how it lives and what
/// it hunts.
///
/// The first thirty-six and their numbers are the sketch's catalogue
/// `ALL` (`docs/records/assets/2026-10-27-nature-sketch/`); the rest come
/// from the presets record, described with the same fields. Names are
/// written into saved worlds: never rename a case. How thick a kind lives
/// is the preset's: `Grazer` and `Hunter` of `nature_specs.dart`.
enum Species {
  redDeer(
    speed: 0.55,
    life: 18,
    meat: 4,
    r: 0.35,
    browse: 1,
    group: (5, 12),
    swim: 3,
    fit: {Habitat.meadow: 1, Habitat.edge: 1, Habitat.forest: 0.7},
    look: SpeciesLook(0xFF9B6A3E, len: 4.2, h: 2.0, leg: 2.2, antler: true),
  ),
  roeDeer(
    speed: 0.65,
    life: 12,
    meat: 2,
    r: 0.6,
    browse: 0.7,
    group: (2, 5),
    swim: 3,
    fit: {Habitat.meadow: 1, Habitat.edge: 1, Habitat.forest: 0.6},
    look: SpeciesLook(0xFFC0905A, len: 3.0, h: 1.5, leg: 1.9),
  ),
  boar(
    speed: 0.45,
    life: 12,
    meat: 3,
    r: 0.8,
    browse: 0.3,
    group: (4, 12),
    swim: 3,
    fit: {
      Habitat.forest: 1,
      Habitat.grove: 1.6,
      Habitat.edge: 0.6,
      Habitat.meadow: 0.2,
    },
    look: SpeciesLook(0xFF4B3B31, len: 3.4, h: 1.8, leg: 1.2),
  ),
  bison(
    speed: 0.32,
    life: 22,
    meat: 8,
    r: 0.2,
    browse: 1.4,
    group: (6, 15),
    swim: 3,
    fit: {Habitat.forest: 1, Habitat.edge: 1, Habitat.meadow: 0.4},
    look: SpeciesLook(0xFF5D4330, len: 5.2, h: 2.8, leg: 1.8),
  ),
  aurochs(
    speed: 0.32,
    life: 20,
    meat: 8,
    r: 0.2,
    browse: 1.4,
    group: (6, 15),
    swim: 3,
    fit: {Habitat.meadow: 1, Habitat.edge: 0.6, Habitat.forest: 0.3},
    look: SpeciesLook(0xFF2C2420, len: 5.2, h: 2.6, leg: 2.0, horns: true),
  ),
  moose(
    speed: 0.45,
    life: 18,
    meat: 6,
    r: 0.3,
    browse: 1.4,
    group: (1, 3),
    swim: 3,
    fit: {Habitat.forest: 1, Habitat.edge: 1, Habitat.meadow: 0.4},
    look: SpeciesLook(0xFF3E2F25, len: 4.8, h: 2.5, leg: 2.7, antler: true),
  ),
  reindeer(
    speed: 0.6,
    life: 15,
    meat: 3,
    r: 0.4,
    browse: 0.8,
    group: (8, 20),
    swim: 3,
    fit: {Habitat.meadow: 1, Habitat.edge: 0.8, Habitat.forest: 0.6},
    look: SpeciesLook(0xFF8D877A, len: 3.8, h: 1.9, leg: 2.0, antler: true),
  ),
  muskOx(
    speed: 0.3,
    life: 20,
    meat: 6,
    r: 0.2,
    browse: 1,
    group: (6, 15),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.6},
    look: SpeciesLook(0xFF3A2E26, len: 4.2, h: 2.4, leg: 1.3, horns: true),
  ),
  wildHorse(
    speed: 0.7,
    life: 20,
    meat: 5,
    r: 0.3,
    browse: 1,
    group: (5, 14),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.5},
    look: SpeciesLook(0xFFA77B4F, len: 4.4, h: 2.0, leg: 2.4, tail: true),
  ),
  saiga(
    speed: 0.8,
    life: 8,
    meat: 2,
    r: 0.8,
    browse: 0.6,
    group: (8, 25),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.3},
    dry: true,
    seldom: true,
    look: SpeciesLook(0xFFC9AB78, len: 3.0, h: 1.5, leg: 1.8, horns: true),
  ),
  camel(
    speed: 0.4,
    life: 30,
    meat: 8,
    r: 0.15,
    browse: 0.8,
    group: (2, 6),
    fit: {Habitat.sand: 1, Habitat.meadow: 1, Habitat.rock: 0.3},
    dry: true,
    seldom: true,
    look: SpeciesLook(0xFFB8905A, len: 4.8, h: 2.6, leg: 2.8),
  ),
  gazelle(
    speed: 0.85,
    life: 10,
    meat: 2,
    r: 0.5,
    browse: 0.5,
    group: (3, 8),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.6},
    dry: true,
    look: SpeciesLook(0xFFD1A86C, len: 2.8, h: 1.4, leg: 1.9, horns: true),
  ),
  wildAss(
    speed: 0.6,
    life: 20,
    meat: 5,
    r: 0.3,
    browse: 0.8,
    group: (3, 8),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.5, Habitat.rock: 0.4},
    look: SpeciesLook(0xFF8F8578, len: 3.8, h: 1.8, leg: 2.0, tail: true),
  ),
  ibex(
    speed: 0.55,
    life: 14,
    meat: 2,
    r: 0.45,
    browse: 0.6,
    group: (3, 8),
    fit: {Habitat.rock: 1, Habitat.meadow: 0.3, Habitat.edge: 0.3},
    look: SpeciesLook(0xFF8A7358, len: 2.8, h: 1.5, leg: 1.6, horns: true),
  ),
  mouflon(
    speed: 0.55,
    life: 12,
    meat: 2,
    r: 0.45,
    browse: 0.6,
    group: (3, 8),
    fit: {Habitat.rock: 1, Habitat.meadow: 0.5, Habitat.edge: 0.5},
    look: SpeciesLook(0xFF7A5236, len: 2.8, h: 1.5, leg: 1.6, horns: true),
  ),
  brownHare(
    speed: 0.8,
    life: 6,
    meat: 1,
    r: 1.5,
    browse: 0.4,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.5},
    stay: true,
    look: SpeciesLook(0xFFA3957B, len: 1.8, h: 1.1, leg: 0.8),
  ),
  mountainHare(
    speed: 0.8,
    life: 6,
    meat: 1,
    r: 1.5,
    browse: 0.4,
    group: (1, 1),
    fit: {Habitat.edge: 1, Habitat.forest: 0.6, Habitat.meadow: 0.6},
    stay: true,
    look: SpeciesLook(0xFFD8D4C8, len: 1.8, h: 1.1, leg: 0.8),
  ),
  tolaiHare(
    speed: 0.8,
    life: 6,
    meat: 1,
    r: 1.5,
    browse: 0.4,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.6},
    stay: true,
    dry: true,
    look: SpeciesLook(0xFFB9A27C, len: 1.7, h: 1.0, leg: 0.8),
  ),
  rabbit(
    speed: 0.7,
    life: 5,
    meat: 1,
    r: 2,
    browse: 0.4,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.edge: 1, Habitat.rock: 0.3},
    stay: true,
    look: SpeciesLook(0xFF9A8A74, len: 1.4, h: 0.9, leg: 0.6),
  ),
  marmot(
    speed: 0.35,
    life: 10,
    meat: 1,
    r: 0.8,
    browse: 0.3,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.rock: 0.5},
    stay: true,
    look: SpeciesLook(0xFFA07A48, len: 1.8, h: 1.0, leg: 0.5),
  ),
  squirrel(
    speed: 0.7,
    life: 6,
    meat: 1,
    r: 1.2,
    group: (1, 1),
    fit: {Habitat.forest: 1, Habitat.grove: 0.6, Habitat.edge: 0.5},
    stay: true,
    trees: true,
    look: SpeciesLook(0xFFB4552A, len: 1.3, h: 0.9, leg: 0.5),
  ),
  beaver(
    speed: 0.35,
    life: 12,
    meat: 1,
    r: 0.3,
    ground: 6,
    group: (2, 4),
    swim: 3,
    fit: {Habitat.shore: 1},
    look: SpeciesLook(0xFF6B4A2E, len: 2.2, h: 1.1, leg: 0.5),
  ),
  seal(
    speed: 0.3,
    life: 25,
    meat: 4,
    r: 0.25,
    ground: 4,
    group: (3, 8),
    swim: Species.seaSwim,
    fit: {Habitat.coast: 1},
    dry: true,
    look: SpeciesLook(0xFF6F7479, len: 2.8, h: 1.0, leg: 0.3),
  ),
  wolf(
    speed: 0.7,
    life: 12,
    r: 0.4,
    ground: 10,
    group: (4, 7),
    swim: 3,
    fit: {Habitat.meadow: 1, Habitat.edge: 1, Habitat.forest: 0.6},
    prey: {
      Species.redDeer: 1,
      Species.boar: 1,
      Species.roeDeer: 0.8,
      Species.bison: 0.6,
      Species.aurochs: 0.6,
      Species.moose: 0.8,
      Species.reindeer: 1,
      Species.muskOx: 0.5,
      Species.wildHorse: 0.8,
      Species.saiga: 1,
      Species.brownHare: 0.15,
      Species.mountainHare: 0.15,
      Species.marmot: 0.2,
      Species.beaver: 0.15,
      Species.argali: 0.8,
      Species.ibex: 0.6,
      Species.mouflon: 0.6,
      Species.yak: 0.5,
      Species.fallowDeer: 1,
    },
    look: SpeciesLook(0xFF8B9096, len: 3.6, h: 1.7, leg: 2.0, tail: true),
  ),
  fox(
    speed: 0.6,
    life: 8,
    r: 0.6,
    ground: 6,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.edge: 1, Habitat.forest: 0.5},
    solo: true,
    stalk: true,
    mice: true,
    prey: {
      Species.brownHare: 1,
      Species.mountainHare: 1,
      Species.rabbit: 1,
      Species.squirrel: 0.5,
      Species.marmot: 0.3,
      Species.roeDeer: 0.2,
      Species.tolaiHare: 1,
    },
    look: SpeciesLook(0xFFC8662C, len: 2.6, h: 1.2, leg: 1.2, tail: true),
  ),
  corsac(
    speed: 0.65,
    life: 8,
    r: 0.6,
    ground: 6,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.6},
    solo: true,
    stalk: true,
    mice: true,
    prey: {Species.brownHare: 1, Species.marmot: 0.8, Species.saiga: 0.1},
    look: SpeciesLook(0xFFB88A56, len: 2.3, h: 1.1, leg: 1.2, tail: true),
  ),
  fennec(
    speed: 0.6,
    life: 10,
    r: 0.6,
    ground: 5,
    group: (1, 1),
    fit: {Habitat.sand: 1, Habitat.meadow: 0.8},
    dry: true,
    solo: true,
    stalk: true,
    mice: true,
    prey: {Species.tolaiHare: 0.5},
    look: SpeciesLook(0xFFE0C48E, len: 1.8, h: 0.9, leg: 0.9, tail: true),
  ),
  jackal(
    speed: 0.65,
    life: 10,
    r: 0.6,
    ground: 6,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.6, Habitat.rock: 0.5},
    solo: true,
    mice: true,
    prey: {
      Species.tolaiHare: 1,
      Species.gazelle: 0.2,
      Species.capeHare: 1,
      Species.rabbit: 1,
      Species.brownHare: 0.8,
      Species.antelope: 0.2,
    },
    look: SpeciesLook(0xFFA48455, len: 2.8, h: 1.3, leg: 1.6, tail: true),
  ),
  arcticFox(
    speed: 0.6,
    life: 8,
    r: 0.8,
    ground: 6,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.6, Habitat.rock: 0.4},
    solo: true,
    stalk: true,
    mice: true,
    prey: {Species.mountainHare: 1},
    look: SpeciesLook(0xFFCFCFCA, len: 2.4, h: 1.1, leg: 1.0, tail: true),
  ),
  wolverine(
    speed: 0.5,
    life: 12,
    r: 0.3,
    ground: 12,
    group: (1, 1),
    fit: {Habitat.forest: 1, Habitat.edge: 1, Habitat.meadow: 0.8},
    solo: true,
    apart: true,
    mice: true,
    prey: {
      Species.reindeer: 0.5,
      Species.mountainHare: 0.8,
      Species.moose: 0.2,
    },
    look: SpeciesLook(0xFF3B2F28, len: 3.0, h: 1.3, leg: 1.0, tail: true),
  ),
  cheetah(
    speed: 0.95,
    life: 12,
    r: 0.3,
    ground: 12,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.6},
    solo: true,
    apart: true,
    prey: {
      Species.gazelle: 1,
      Species.saiga: 1,
      Species.tolaiHare: 0.3,
      Species.brownHare: 0.3,
      Species.antelope: 1,
      Species.capeHare: 0.3,
      Species.warthog: 0.3,
    },
    look: SpeciesLook(0xFFD4B05E, len: 3.6, h: 1.4, leg: 2.2, tail: true),
  ),
  hyena(
    speed: 0.6,
    life: 15,
    r: 0.3,
    ground: 12,
    group: (3, 6),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.7, Habitat.rock: 0.5},
    prey: {
      Species.gazelle: 1,
      Species.wildAss: 0.8,
      Species.camel: 0.5,
      Species.tolaiHare: 0.2,
      Species.antelope: 1,
      Species.zebra: 0.8,
      Species.warthog: 0.6,
      Species.buffalo: 0.3,
      Species.capeHare: 0.2,
    },
    look: SpeciesLook(0xFF9A8662, len: 3.4, h: 1.8, leg: 1.8, tail: true),
  ),
  brownBear(
    speed: 0.35,
    life: 25,
    r: 0.2,
    ground: 10,
    group: (1, 1),
    swim: 3,
    fit: {Habitat.forest: 1, Habitat.grove: 1.4, Habitat.edge: 0.6},
    solo: true,
    apart: true,
    forage: true,
    prey: {
      Species.boar: 1,
      Species.redDeer: 0.7,
      Species.roeDeer: 0.5,
      Species.moose: 0.6,
      Species.reindeer: 0.5,
      Species.muskOx: 0.3,
      Species.beaver: 0.2,
      Species.marmot: 0.5,
      Species.argali: 0.3,
      Species.ibex: 0.3,
      Species.mouflon: 0.3,
      Species.fallowDeer: 0.5,
    },
    look: SpeciesLook(0xFF5A3B26, len: 4.6, h: 2.8, leg: 1.6),
  ),
  polarBear(
    speed: 0.4,
    life: 25,
    r: 0.2,
    ground: 12,
    group: (1, 1),
    swim: Species.seaSwim,
    fit: {Habitat.coast: 1, Habitat.meadow: 0.3},
    dry: true,
    solo: true,
    apart: true,
    prey: {Species.seal: 1},
    look: SpeciesLook(0xFFECE8DC, len: 4.8, h: 2.6, leg: 1.6),
  ),
  lynx(
    speed: 0.5,
    life: 15,
    r: 0.3,
    ground: 8,
    group: (1, 1),
    fit: {Habitat.forest: 1, Habitat.edge: 0.6},
    solo: true,
    apart: true,
    stalk: true,
    prey: {
      Species.roeDeer: 1,
      Species.brownHare: 0.6,
      Species.mountainHare: 1,
      Species.redDeer: 0.3,
      Species.reindeer: 0.3,
      Species.squirrel: 0.3,
      Species.rabbit: 1,
      Species.fallowDeer: 0.5,
    },
    look: SpeciesLook(0xFFB49866, len: 3.0, h: 1.6, leg: 1.8),
  ),
  tiger(
    speed: 0.5,
    life: 16,
    r: 0.25,
    ground: 16,
    group: (1, 1),
    swim: 3,
    fit: {Habitat.forest: 1, Habitat.edge: 1},
    solo: true,
    apart: true,
    stalk: true,
    prey: {
      Species.boar: 1,
      Species.redDeer: 1,
      Species.moose: 0.8,
      Species.reindeer: 0.6,
      Species.roeDeer: 0.5,
      Species.sambar: 1,
      Species.antelope: 0.8,
      Species.buffalo: 0.5,
      Species.tapir: 0.5,
    },
    look: SpeciesLook(0xFFD07A2E, len: 5.0, h: 2.2, leg: 2.0, tail: true),
  ),

  // Beyond the sketch: the animals of the other nine presets.
  sambar(
    speed: 0.5,
    life: 16,
    meat: 6,
    r: 0.3,
    browse: 1.2,
    group: (1, 4),
    swim: 3,
    fit: {
      Habitat.forest: 1,
      Habitat.edge: 1,
      Habitat.grove: 0.8,
      Habitat.meadow: 0.4,
    },
    look: SpeciesLook(0xFF5A4634, len: 4.6, h: 2.3, leg: 2.2, antler: true),
  ),
  tapir(
    speed: 0.35,
    life: 25,
    meat: 6,
    r: 0.2,
    browse: 0.8,
    group: (1, 2),
    swim: 3,
    fit: {
      Habitat.forest: 1,
      Habitat.grove: 1,
      Habitat.edge: 0.8,
      Habitat.meadow: 0.2,
    },
    look: SpeciesLook(0xFF3A3A3E, len: 4.2, h: 2.0, leg: 1.3),
  ),
  monkey(
    speed: 0.6,
    life: 20,
    meat: 1,
    r: 0.5,
    group: (5, 15),
    fit: {Habitat.grove: 1, Habitat.forest: 1, Habitat.edge: 0.6},
    trees: true,
    look: SpeciesLook(0xFF8A6A48, len: 1.8, h: 1.2, leg: 0.8, tail: true),
  ),
  elephant(
    speed: 0.4,
    life: 60,
    meat: 12,
    r: 0.08,
    browse: 2,
    group: (4, 12),
    swim: 3,
    fit: {
      Habitat.meadow: 1,
      Habitat.edge: 1,
      Habitat.grove: 1,
      Habitat.forest: 0.8,
    },
    look: SpeciesLook(0xFF7D7A76, len: 6.5, h: 3.6, leg: 2.8, tail: true),
  ),
  rhinoceros(
    speed: 0.35,
    life: 40,
    meat: 10,
    r: 0.1,
    browse: 1.4,
    group: (1, 2),
    swim: 3,
    fit: {Habitat.meadow: 1, Habitat.edge: 1, Habitat.forest: 0.4},
    look: SpeciesLook(0xFF6E6A64, len: 5.2, h: 2.6, leg: 1.4, horns: true),
  ),
  argali(
    speed: 0.6,
    life: 12,
    meat: 3,
    r: 0.35,
    browse: 0.7,
    group: (4, 12),
    fit: {Habitat.rock: 1, Habitat.meadow: 0.8, Habitat.edge: 0.3},
    look: SpeciesLook(0xFF9A7A58, len: 3.4, h: 1.9, leg: 1.9, horns: true),
  ),
  yak(
    speed: 0.3,
    life: 22,
    meat: 8,
    r: 0.2,
    browse: 1.4,
    group: (5, 15),
    fit: {Habitat.meadow: 1, Habitat.rock: 0.6, Habitat.edge: 0.4},
    look: SpeciesLook(
      0xFF2E2722,
      len: 4.8,
      h: 2.6,
      leg: 1.4,
      horns: true,
      tail: true,
    ),
  ),
  otter(
    speed: 0.45,
    life: 10,
    meat: 1,
    r: 0.4,
    ground: 6,
    group: (1, 3),
    swim: 3,
    fit: {Habitat.shore: 1},
    look: SpeciesLook(0xFF4E3B2A, len: 2.0, h: 0.8, leg: 0.4, tail: true),
  ),
  walrus(
    speed: 0.2,
    life: 35,
    meat: 10,
    r: 0.12,
    ground: 4,
    group: (5, 15),
    swim: Species.seaSwim,
    fit: {Habitat.coast: 1},
    dry: true,
    look: SpeciesLook(0xFF8A6A58, len: 4.4, h: 1.4, leg: 0.3),
  ),
  antelope(
    speed: 0.8,
    life: 15,
    meat: 3,
    r: 0.5,
    browse: 0.8,
    group: (8, 25),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.6, Habitat.sand: 0.3},
    look: SpeciesLook(0xFF9A7650, len: 3.4, h: 1.7, leg: 2.0, horns: true),
  ),
  zebra(
    speed: 0.75,
    life: 20,
    meat: 5,
    r: 0.3,
    browse: 1,
    group: (5, 15),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.5},
    look: SpeciesLook(0xFFCFC8BA, len: 4.2, h: 2.0, leg: 2.2, tail: true),
  ),
  buffalo(
    speed: 0.35,
    life: 22,
    meat: 9,
    r: 0.2,
    browse: 1.4,
    group: (8, 20),
    swim: 3,
    fit: {Habitat.meadow: 1, Habitat.edge: 0.8, Habitat.forest: 0.3},
    look: SpeciesLook(0xFF3A322C, len: 5.0, h: 2.6, leg: 1.6, horns: true),
  ),
  warthog(
    speed: 0.5,
    life: 15,
    meat: 2,
    r: 0.6,
    browse: 0.5,
    group: (2, 6),
    fit: {Habitat.meadow: 1, Habitat.edge: 0.6, Habitat.sand: 0.3},
    look: SpeciesLook(0xFF6E5A4A, len: 2.8, h: 1.5, leg: 1.0, tail: true),
  ),
  giraffe(
    speed: 0.5,
    life: 25,
    meat: 10,
    r: 0.15,
    browse: 0.6,
    group: (3, 10),
    fit: {
      Habitat.edge: 1,
      Habitat.grove: 1,
      Habitat.meadow: 0.6,
      Habitat.forest: 0.4,
    },
    dry: true,
    seldom: true,
    look: SpeciesLook(0xFFC9A050, len: 4.6, h: 4.4, leg: 3.2),
  ),
  capeHare(
    speed: 0.8,
    life: 6,
    meat: 1,
    r: 1.5,
    browse: 0.4,
    group: (1, 1),
    fit: {Habitat.meadow: 1, Habitat.sand: 0.6, Habitat.edge: 0.5},
    stay: true,
    dry: true,
    look: SpeciesLook(0xFFB0A080, len: 1.7, h: 1.0, leg: 0.8),
  ),
  hippopotamus(
    speed: 0.3,
    life: 40,
    meat: 12,
    r: 0.12,
    browse: 1.5,
    ground: 6,
    group: (4, 12),
    swim: 3,
    fit: {Habitat.shore: 1},
    look: SpeciesLook(0xFF6A5A5E, len: 5.0, h: 2.2, leg: 0.8),
  ),
  fallowDeer(
    speed: 0.6,
    life: 16,
    meat: 3,
    r: 0.4,
    browse: 0.8,
    group: (4, 10),
    swim: 3,
    fit: {
      Habitat.meadow: 1,
      Habitat.edge: 1,
      Habitat.grove: 0.8,
      Habitat.forest: 0.6,
    },
    look: SpeciesLook(0xFFB07A48, len: 3.4, h: 1.7, leg: 2.0, antler: true),
  ),
  sable(
    speed: 0.6,
    life: 10,
    r: 0.6,
    ground: 5,
    group: (1, 1),
    fit: {Habitat.forest: 1, Habitat.grove: 0.6, Habitat.edge: 0.6},
    solo: true,
    stalk: true,
    mice: true,
    prey: {Species.squirrel: 1, Species.mountainHare: 0.3},
    look: SpeciesLook(0xFF3D2A1E, len: 1.6, h: 0.8, leg: 0.6, tail: true),
  ),
  leopard(
    speed: 0.6,
    life: 15,
    r: 0.3,
    ground: 12,
    group: (1, 1),
    fit: {
      Habitat.forest: 1,
      Habitat.edge: 1,
      Habitat.grove: 1,
      Habitat.rock: 0.8,
      Habitat.meadow: 0.4,
    },
    solo: true,
    apart: true,
    stalk: true,
    prey: {
      Species.antelope: 1,
      Species.fallowDeer: 1,
      Species.sambar: 0.8,
      Species.ibex: 0.8,
      Species.mouflon: 0.8,
      Species.warthog: 0.8,
      Species.boar: 0.6,
      Species.monkey: 0.5,
      Species.capeHare: 0.3,
      Species.brownHare: 0.3,
      Species.rabbit: 0.3,
    },
    look: SpeciesLook(0xFFC9A04E, len: 3.8, h: 1.6, leg: 1.7, tail: true),
  ),
  slothBear(
    speed: 0.35,
    life: 25,
    r: 0.25,
    ground: 10,
    group: (1, 1),
    fit: {Habitat.forest: 1, Habitat.grove: 1.4, Habitat.edge: 0.6},
    solo: true,
    apart: true,
    forage: true,
    prey: {Species.boar: 0.5, Species.sambar: 0.3, Species.monkey: 0.2},
    look: SpeciesLook(0xFF2A2420, len: 4.0, h: 2.2, leg: 1.4),
  ),
  crocodile(
    speed: 0.3,
    life: 40,
    // 0.15 in the presets record: crocodiles come at 0.7 to 0.9 of what a
    // river feeds and took decades to fill it, the delta's 25 % off their
    // number; at 0.8, 8 % (the crocodile in «Подстройки пресетов» of
    // `docs/records/2026-10-27-world-nature-report.md`).
    r: 0.8,
    ground: 6,
    group: (1, 1),
    swim: 3,
    fit: {Habitat.shore: 1},
    solo: true,
    stalk: true,
    ambush: true,
    prey: {
      Species.antelope: 1,
      Species.zebra: 0.8,
      Species.sambar: 0.8,
      Species.wildAss: 0.6,
      Species.boar: 0.6,
      Species.warthog: 0.6,
      Species.buffalo: 0.5,
      Species.capeHare: 0.2,
      Species.monkey: 0.2,
    },
    look: SpeciesLook(0xFF4E5A3A, len: 5.0, h: 0.9, leg: 0.4, tail: true),
  ),
  snowLeopard(
    speed: 0.55,
    life: 15,
    r: 0.3,
    ground: 14,
    group: (1, 1),
    fit: {Habitat.rock: 1, Habitat.meadow: 0.6, Habitat.edge: 0.5},
    solo: true,
    apart: true,
    stalk: true,
    prey: {
      Species.ibex: 1,
      Species.argali: 1,
      Species.marmot: 0.5,
      Species.tolaiHare: 0.3,
      Species.yak: 0.3,
    },
    look: SpeciesLook(0xFFC8C4B8, len: 3.6, h: 1.5, leg: 1.5, tail: true),
  ),
  lion(
    speed: 0.55,
    life: 15,
    r: 0.3,
    ground: 14,
    group: (3, 7),
    fit: {
      Habitat.meadow: 1,
      Habitat.edge: 1,
      Habitat.grove: 0.6,
      Habitat.sand: 0.4,
    },
    prey: {
      Species.zebra: 1,
      Species.antelope: 1,
      Species.buffalo: 1,
      Species.wildAss: 0.8,
      Species.fallowDeer: 0.8,
      Species.warthog: 0.6,
      Species.boar: 0.6,
      Species.giraffe: 0.5,
      Species.mouflon: 0.5,
      Species.ibex: 0.3,
    },
    look: SpeciesLook(0xFFC49A5A, len: 4.8, h: 2.2, leg: 2.0, tail: true),
  ),
  monitorLizard(
    speed: 0.4,
    life: 30,
    r: 0.3,
    ground: 10,
    group: (1, 1),
    swim: 3,
    fit: {
      Habitat.meadow: 1,
      Habitat.edge: 1,
      Habitat.grove: 0.8,
      Habitat.forest: 0.6,
      Habitat.sand: 0.6,
    },
    solo: true,
    stalk: true,
    scavenger: true,
    prey: {Species.boar: 1, Species.sambar: 0.6},
    look: SpeciesLook(0xFF5A5440, len: 3.0, h: 0.8, leg: 0.5, tail: true),
  );

  const Species({
    required this.speed,
    required this.life,
    this.meat = 0,
    required this.r,
    this.browse = 0,
    this.ground = 0,
    required this.group,
    this.swim = 0,
    required this.fit,
    this.stay = false,
    this.dry = false,
    this.seldom = false,
    this.trees = false,
    this.solo = false,
    this.apart = false,
    this.stalk = false,
    this.ambush = false,
    this.mice = false,
    this.forage = false,
    this.scavenger = false,
    this.prey = const {},
    required this.look,
  });

  /// [swim] of those that go by sea as on land.
  static const seaSwim = 99;

  /// Cells walked in a second of the sketch.
  final double speed;

  /// Years an animal lives, give or take a fifth.
  final double life;

  /// How many hungry hunters of a group one caught animal feeds; 0 for
  /// those no one hunts.
  final double meat;

  /// Young a year per animal while the land holds more than there are.
  final double r;

  /// How much it grazes: eats grass and bites off seedlings; 0 for those
  /// that do not eat grass, whose number then does not follow the grass.
  final double browse;

  /// Size of its home ground in cells: no other of its kind lives nearer;
  /// 0 for none.
  final int ground;

  /// The smallest and the largest group: a herd, a pack, a family.
  final (int, int) group;

  /// How many cells of water it swims across: 0 for none, [seaSwim] for
  /// those that go by sea.
  final int swim;

  /// How much each kind of ground counts as its own; kinds not named
  /// count nothing.
  final Map<Habitat, double> fit;

  /// Stays where it is born: does not leave over the edge when there are
  /// too many. The kinds that stay are the small grazers: they live 2.5
  /// times as thick as the presets record says, and the first hunters
  /// count them at the record's number, 0.4 of theirs.
  final bool stay;

  /// Gets its water from its food and does not seek water.
  final bool dry;

  /// With [dry]: drinks seldom and ranges far from water, but land with no
  /// way to water is no land to it.
  final bool seldom;

  /// Lives up in the trees: stands in the crown and burns more often.
  final bool trees;

  /// Lives alone, not in a group; the young leave their mother.
  final bool solo;

  /// With [solo]: a mother leads her young away from any grown one of her
  /// kind.
  final bool apart;

  /// Steals up on prey, which does not see it coming.
  final bool stalk;

  /// Lies in wait by the water and takes those that come to it to drink:
  /// it goes only for prey at the water's edge, and its place keeps to the
  /// bank, going along it to where its prey drinks, never off over the
  /// dry land after a herd.
  final bool ambush;

  /// Catches mice: feeds outside the hunt, more on open land.
  final bool mice;

  /// Eats fruit, nuts and roots: feeds outside the hunt, most in groves.
  final bool forage;

  /// Eats carrion, eggs and fish on the shore: of all hunters it finds the
  /// most to eat outside the hunt.
  final bool scavenger;

  /// What it hunts and how much each is worth to it; empty for grazers.
  final Map<Species, double> prey;

  /// How it is drawn.
  final SpeciesLook look;

  /// Whether it hunts.
  bool get hunter => prey.isNotEmpty;

  /// Finds unpictured aquatic prey at a suitable bank during natural rests.
  bool get waterForager => this == seal || this == walrus || this == otter;
}
