import '../preset.dart';
import 'species.dart';

/// The water a bank-dwelling grazer lives along.
enum Bank {
  /// Lakes, rivers, streams and springs.
  fresh,

  /// The sea.
  sea,
}

/// How a preset keeps one grazing kind: how thick it lives and where.
///
/// Exactly one of [dens] and [bank] says how many there are.
final class Grazer {
  const Grazer({
    this.dens,
    this.bank,
    this.bankOn,
    this.fit,
    this.island,
    this.largest = false,
  }) : assert((dens == null) != (bank == null)),
       assert((bank == null) == (bankOn == null));

  /// Animals per 1000 cells of fitting land (the sum of [Species.fit]).
  final double? dens;

  /// One animal to so many cells of bank along [bankOn].
  final int? bank;

  /// The water whose bank [bank] counts.
  final Bank? bankOn;

  /// The preset's own table of fitting ground instead of [Species.fit].
  final Map<Habitat, double>? fit;

  /// Lives only on pieces of land of at least so many cells.
  final int? island;

  /// Lives only on the largest piece of land.
  final bool largest;
}

/// How a preset keeps one hunting kind: one to so many grazers, or one to
/// so many cells of river.
///
/// Exactly one of [ratio] and [perRiver] says how many there are.
final class Hunter {
  const Hunter(
    double this.ratio, {
    this.ratioOf,
    this.fit,
    this.largest = false,
  }) : perRiver = null;

  /// One to [perRiver] cells of river on the start, whatever the grazers:
  /// the crocodile. After the start it follows its prey as every hunter
  /// does, at the start's prey to one.
  const Hunter.perRiver(int this.perRiver, {this.fit, this.largest = false})
    : ratio = null,
      ratioOf = null;

  /// One hunter to so many grazers on the start, small grazers counted
  /// at the presets record's number; null for [perRiver].
  final double? ratio;

  /// One hunter to so many cells of river; null for [ratio].
  final int? perRiver;

  /// Only these grazers count for [ratio]; null for every grazer.
  final List<Species>? ratioOf;

  /// The preset's own table of fitting ground instead of [Species.fit].
  final Map<Habitat, double>? fit;

  /// Lives only on the largest piece of land.
  final bool largest;
}

/// What a preset's nature holds: its animals, its grass and its fires.
final class NatureSpec {
  const NatureSpec({
    required this.grazers,
    required this.hunters,
    required this.grass,
    required this.open,
    required this.lightningYears,
    this.treesNear,
  });

  /// The grazing kinds, counted by the land; none of them hunts.
  final Map<Species, Grazer> grazers;

  /// The hunting kinds, counted by the grazers or by the river; each of
  /// them hunts ([Species.hunter]).
  final Map<Species, Hunter> hunters;

  /// The most grass a meadow grows.
  final double grass;

  /// Share of the land without rock where trees could stand that stays
  /// meadow for good.
  final double open;

  /// Years between fires lit by lightning on the map, on average; only
  /// where the start conditions have fire.
  final int lightningYears;

  /// How many steps from the water trees stand at most, as the sketch's
  /// `treesNear`; null where they stand anywhere. The design's section
  /// «Лес» keeps the forest off the steppe and the desert «дальше двух
  /// клеток от воды»; creation's tree ground does not, so the forest does.
  final int? treesNear;
}

/// The nature of every preset: the six of the sketch with the sketch's
/// numbers, the other nine from the presets record
/// `2026-10-26-world-presets-design.md`. Small grazers live 2.5 times as
/// thick as the record says.
const natureSpecs = <Preset, NatureSpec>{
  Preset.taiga: NatureSpec(
    grazers: {
      Species.moose: Grazer(dens: 4),
      Species.roeDeer: Grazer(dens: 3),
      Species.reindeer: Grazer(
        dens: 2,
        fit: {Habitat.forest: 1, Habitat.edge: 1, Habitat.meadow: 0.8},
      ),
      Species.boar: Grazer(dens: 3),
      Species.mountainHare: Grazer(dens: 30),
      Species.squirrel: Grazer(dens: 25),
      Species.beaver: Grazer(bank: 12, bankOn: Bank.fresh),
    },
    hunters: {
      Species.wolf: Hunter(8),
      Species.fox: Hunter(10),
      Species.brownBear: Hunter(15),
      Species.lynx: Hunter(25),
      Species.wolverine: Hunter(40),
      Species.tiger: Hunter(60),
      // The record counts sables at 3 per 1000 cells: one to 3.3
      // squirrels at the record's number of them, 10 per 1000 cells.
      Species.sable: Hunter(3.3, ratioOf: [Species.squirrel]),
    },
    grass: 0.8,
    open: 0.04,
    lightningYears: 150,
  ),
  Preset.jungle: NatureSpec(
    grazers: {
      Species.boar: Grazer(dens: 4),
      Species.sambar: Grazer(dens: 3),
      Species.tapir: Grazer(dens: 2),
      Species.monkey: Grazer(dens: 8),
      Species.elephant: Grazer(dens: 0.5),
      Species.rhinoceros: Grazer(dens: 0.3),
    },
    hunters: {
      Species.tiger: Hunter(25),
      Species.leopard: Hunter(20),
      Species.slothBear: Hunter(30),
      Species.crocodile: Hunter.perRiver(30),
    },
    grass: 1,
    open: 0.03,
    lightningYears: 500,
  ),
  Preset.highlands: NatureSpec(
    grazers: {
      Species.ibex: Grazer(dens: 6),
      Species.argali: Grazer(dens: 5),
      Species.yak: Grazer(dens: 3),
      Species.marmot: Grazer(dens: 25),
      Species.tolaiHare: Grazer(dens: 10),
    },
    hunters: {
      Species.snowLeopard: Hunter(20),
      Species.wolf: Hunter(12),
      Species.brownBear: Hunter(25),
      Species.fox: Hunter(15),
    },
    grass: 0.7,
    open: 0.35,
    lightningYears: 300,
  ),
  Preset.midlands: NatureSpec(
    grazers: {
      Species.redDeer: Grazer(dens: 6),
      Species.roeDeer: Grazer(dens: 5),
      Species.boar: Grazer(dens: 5),
      Species.mouflon: Grazer(dens: 2),
      Species.aurochs: Grazer(dens: 2),
      Species.brownHare: Grazer(dens: 20),
      Species.squirrel: Grazer(dens: 15),
    },
    hunters: {
      Species.brownBear: Hunter(15),
      Species.wolf: Hunter(10),
      Species.fox: Hunter(10),
      Species.lynx: Hunter(25),
    },
    grass: 1,
    open: 0.15,
    lightningYears: 500,
  ),
  Preset.steppe: NatureSpec(
    grazers: {
      Species.wildHorse: Grazer(dens: 8),
      Species.aurochs: Grazer(dens: 4),
      Species.saiga: Grazer(dens: 10),
      Species.marmot: Grazer(dens: 15),
      Species.brownHare: Grazer(dens: 25),
    },
    hunters: {
      Species.wolf: Hunter(15),
      Species.corsac: Hunter(12),
      Species.cheetah: Hunter(50),
    },
    grass: 0.9,
    open: 0,
    lightningYears: 150,
    treesNear: 2,
  ),
  Preset.desert: NatureSpec(
    grazers: {
      Species.camel: Grazer(dens: 2),
      Species.gazelle: Grazer(dens: 3),
      Species.wildAss: Grazer(dens: 2),
      Species.tolaiHare: Grazer(dens: 8),
      Species.ibex: Grazer(dens: 2),
    },
    hunters: {
      Species.jackal: Hunter(10),
      Species.fennec: Hunter(10),
      Species.cheetah: Hunter(25),
      Species.hyena: Hunter(30),
    },
    grass: 0.45,
    open: 0,
    lightningYears: 300,
    treesNear: 2,
  ),
  Preset.lakeland: NatureSpec(
    grazers: {
      Species.moose: Grazer(dens: 3),
      Species.redDeer: Grazer(dens: 3),
      Species.roeDeer: Grazer(dens: 2),
      Species.beaver: Grazer(bank: 12, bankOn: Bank.fresh),
      Species.otter: Grazer(bank: 15, bankOn: Bank.fresh),
      Species.mountainHare: Grazer(dens: 20),
    },
    hunters: {
      Species.brownBear: Hunter(15),
      // Counted on the grazers wolves hunt, not on the otters of the many
      // banks: one to 10 of all of them left a wolf 1.5 deer to live on,
      // and the wolves starved nine times in 500 years.
      Species.wolf: Hunter(
        10,
        ratioOf: [
          Species.moose,
          Species.redDeer,
          Species.roeDeer,
          Species.beaver,
          Species.mountainHare,
        ],
      ),
      // One to ten, as in the presets record. At 9.5 from R43 of
      // `docs/records/2026-10-27-world-nature-report.md` until a she
      // came to open land of only hes: then none of 16 worlds lost its
      // foxes at ten.
      Species.fox: Hunter(10),
      Species.lynx: Hunter(25),
    },
    grass: 0.9,
    open: 0.2,
    lightningYears: 300,
  ),
  Preset.tundra: NatureSpec(
    grazers: {
      Species.reindeer: Grazer(dens: 10),
      Species.muskOx: Grazer(dens: 2),
      Species.mountainHare: Grazer(
        dens: 12,
        fit: {Habitat.meadow: 1, Habitat.edge: 1},
      ),
      Species.seal: Grazer(bank: 12, bankOn: Bank.sea),
      Species.walrus: Grazer(bank: 30, bankOn: Bank.sea),
    },
    hunters: {
      Species.wolf: Hunter(15),
      // One to eight in the sketch; the game's tundra feeds fewer hares,
      // and at eight the arctic foxes stood at the edge of ten and died
      // out in one world of eight. At 5.5 none did in 36 (R36 in
      // `docs/records/2026-10-27-world-nature-report.md`).
      Species.arcticFox: Hunter(5.5),
      Species.wolverine: Hunter(40),
      Species.brownBear: Hunter(30, fit: {Habitat.meadow: 1, Habitat.edge: 1}),
      Species.polarBear: Hunter(10, ratioOf: [Species.seal]),
    },
    grass: 0.6,
    open: 0.85,
    lightningYears: 500,
  ),
  Preset.broadleaf: NatureSpec(
    grazers: {
      Species.redDeer: Grazer(dens: 6),
      Species.roeDeer: Grazer(dens: 6),
      Species.boar: Grazer(dens: 6),
      Species.bison: Grazer(dens: 3),
      Species.aurochs: Grazer(dens: 2),
      Species.brownHare: Grazer(dens: 25),
      Species.squirrel: Grazer(dens: 20),
      Species.beaver: Grazer(bank: 12, bankOn: Bank.fresh),
    },
    hunters: {
      Species.wolf: Hunter(10),
      Species.fox: Hunter(10),
      Species.brownBear: Hunter(20),
      Species.lynx: Hunter(25),
    },
    grass: 1,
    open: 0.15,
    lightningYears: 500,
  ),
  Preset.savanna: NatureSpec(
    grazers: {
      Species.antelope: Grazer(dens: 12),
      Species.zebra: Grazer(dens: 8),
      Species.buffalo: Grazer(dens: 4),
      Species.warthog: Grazer(dens: 4),
      Species.giraffe: Grazer(dens: 2),
      Species.capeHare: Grazer(dens: 10),
      Species.elephant: Grazer(dens: 1),
      Species.hippopotamus: Grazer(bank: 20, bankOn: Bank.fresh),
      Species.rhinoceros: Grazer(dens: 0.5),
    },
    hunters: {
      Species.lion: Hunter(25),
      Species.hyena: Hunter(20),
      Species.jackal: Hunter(20),
      Species.leopard: Hunter(30),
      Species.cheetah: Hunter(40),
      Species.crocodile: Hunter.perRiver(30),
    },
    grass: 0.9,
    open: 0.6,
    lightningYears: 300,
  ),
  Preset.marsh: NatureSpec(
    grazers: {
      Species.boar: Grazer(dens: 4),
      Species.moose: Grazer(dens: 3),
      Species.beaver: Grazer(bank: 12, bankOn: Bank.fresh),
      Species.otter: Grazer(bank: 15, bankOn: Bank.fresh),
      Species.mountainHare: Grazer(dens: 12.5),
    },
    hunters: {
      Species.wolf: Hunter(12),
      Species.fox: Hunter(12),
      Species.brownBear: Hunter(20),
      Species.lynx: Hunter(30),
    },
    grass: 1,
    // At 0.25 the forest of all less grew 3.2 points past its start into
    // the open fen; at 0.3, 2.8, and the usual forest holds closer (R39 in
    // `docs/records/2026-10-27-world-nature-report.md`).
    open: 0.3,
    lightningYears: 500,
  ),
  Preset.archipelago: NatureSpec(
    grazers: {
      Species.ibex: Grazer(dens: 4),
      Species.mouflon: Grazer(dens: 2),
      Species.boar: Grazer(dens: 2, island: 300),
      // Off the sketch, which keeps rabbits on every island (R44 in
      // `docs/records/2026-10-27-world-nature-report.md`): with
      // all more the forest leaves an islet of 70 to 124 cells room for
      // ten rabbits at most, and they die out there by chance; the sketch
      // with as much forest feeds them on more land and holds.
      Species.rabbit: Grazer(dens: 20, island: 130),
      Species.seal: Grazer(bank: 10, bankOn: Bank.sea),
    },
    hunters: {Species.fox: Hunter(15, largest: true)},
    grass: 0.9,
    open: 0.25,
    lightningYears: 300,
  ),
  Preset.drySubtropics: NatureSpec(
    grazers: {
      Species.ibex: Grazer(dens: 6),
      Species.mouflon: Grazer(dens: 6),
      Species.fallowDeer: Grazer(dens: 3),
      Species.boar: Grazer(dens: 3),
      Species.wildAss: Grazer(dens: 2),
      Species.rabbit: Grazer(dens: 25),
      Species.brownHare: Grazer(dens: 10),
    },
    hunters: {
      Species.wolf: Hunter(12),
      Species.fox: Hunter(12),
      Species.jackal: Hunter(20),
      Species.lynx: Hunter(30),
      Species.brownBear: Hunter(30),
      Species.leopard: Hunter(40),
      Species.lion: Hunter(50),
    },
    grass: 0.7,
    open: 0.35,
    lightningYears: 300,
  ),
  Preset.delta: NatureSpec(
    grazers: {
      Species.hippopotamus: Grazer(bank: 20, bankOn: Bank.fresh),
      Species.buffalo: Grazer(dens: 3),
      Species.antelope: Grazer(dens: 4),
      Species.boar: Grazer(dens: 3),
      Species.wildAss: Grazer(dens: 2),
      Species.capeHare: Grazer(dens: 7.5),
      Species.otter: Grazer(bank: 15, bankOn: Bank.fresh),
    },
    hunters: {
      Species.jackal: Hunter(15),
      Species.tiger: Hunter(30),
      Species.lion: Hunter(40),
      Species.crocodile: Hunter.perRiver(30),
    },
    grass: 1,
    open: 0.5,
    lightningYears: 300,
  ),
  Preset.volcanicIsland: NatureSpec(
    grazers: {Species.boar: Grazer(dens: 4), Species.sambar: Grazer(dens: 2)},
    hunters: {Species.monitorLizard: Hunter(20)},
    grass: 0.9,
    open: 0.15,
    lightningYears: 200,
  ),
};
