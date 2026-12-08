import 'start_conditions.dart';

/// The fifteen land presets, in the order of the design.
enum Preset {
  taiga,
  jungle,
  highlands,
  midlands,
  steppe,
  desert,
  lakeland,
  tundra,
  broadleaf,
  savanna,
  marsh,
  archipelago,
  drySubtropics,
  delta,
  volcanicIsland;

  /// How cold the low land of the preset is, from 0, where none needs a
  /// roof, to 1, the tundra: what drives people to build dwellings. A cell
  /// higher up is colder ([PeopleMap.cold]).
  double get cold => switch (this) {
    tundra => 1.0,
    taiga => 0.8,
    highlands => 0.5,
    broadleaf || lakeland || marsh || midlands => 0.4,
    steppe => 0.3,
    desert || drySubtropics || delta || archipelago || volcanicIsland => 0.1,
    savanna => 0.05,
    jungle => 0.0,
  };
}

/// One of the three steps of a setting.
enum Amount { less, usual, more }

/// A value at each of the three steps of a setting.
final class Levels<T> {
  const Levels(this.less, this.usual, this.more);

  /// The same value at every step.
  const Levels.same(T value) : this(value, value, value);

  final T less;
  final T usual;
  final T more;

  /// The value at step [a].
  T of(Amount a) => switch (a) {
    Amount.less => less,
    Amount.usual => usual,
    Amount.more => more,
  };
}

/// A whole-number range, both ends included.
final class Span {
  const Span(this.low, this.high);

  /// Nothing: used for what a preset does not have.
  static const none = Span(0, 0);

  final int low;
  final int high;
}

/// What a tree gives and how it stands.
enum TreeKind { building, fruit, shrub, reed, fuel }

/// The tree species of the catalogue. [growYears] is the age of a grown tree,
/// [lifeYears] the longest it lives.
enum Tree {
  spruce(TreeKind.building, 40, 300),
  pine(TreeKind.building, 35, 300),
  larch(TreeKind.building, 30, 400),
  fir(TreeKind.building, 40, 200),
  birch(TreeKind.building, 15, 100),
  oak(TreeKind.building, 60, 400),
  beech(TreeKind.building, 50, 300),
  linden(TreeKind.building, 30, 300),
  alder(TreeKind.building, 12, 100),
  willow(TreeKind.building, 8, 60),
  wildApple(TreeKind.fruit, 8, 90),
  hazel(TreeKind.fruit, 5, 50),
  datePalm(TreeKind.fruit, 8, 100),
  coconutPalm(TreeKind.fruit, 7, 80),
  banana(TreeKind.fruit, 2, 20),
  mango(TreeKind.fruit, 6, 150),
  breadfruit(TreeKind.fruit, 6, 80),
  kapok(TreeKind.building, 40, 200),
  bamboo(TreeKind.building, 3, 40),
  acacia(TreeKind.building, 20, 150),
  baobab(TreeKind.fruit, 80, 1000),
  olive(TreeKind.fruit, 10, 500),
  cypress(TreeKind.building, 30, 500),
  fig(TreeKind.fruit, 4, 80),
  wildGrape(TreeKind.fruit, 3, 60),
  reed(TreeKind.reed, 1, 20),
  dwarfBirch(TreeKind.fuel, 10, 60),
  mangrove(TreeKind.building, 15, 100),
  shrub(TreeKind.shrub, 3, 40);

  const Tree(this.kind, this.growYears, this.lifeYears);

  final TreeKind kind;
  final int growYears;

  /// The longest a tree of the species lives, in years.
  final int lifeYears;

  /// Whether the species stands only by the water, in every preset.
  bool get byWater => switch (this) {
    willow || coconutPalm || mangrove || reed => true,
    _ => false,
  };
}

/// How a deposit lies and is worked.
enum DepositKind {
  vein,
  outcrop,
  bog,
  placer,
  ironSand,
  laterite,
  meteorite,

  /// Salt of lakes, sea and salt flats.
  pan,
}

/// How many deposits of an ore a preset has on a 104 by 104 map.
enum Abundance {
  rare(Span(1, 3)),
  medium(Span(4, 8)),
  many(Span(9, 14));

  const Abundance(this.count);

  final Span count;
}

/// One kind of deposit a preset lays.
final class DepositSpec {
  const DepositSpec(
    this.ore,
    this.kind,
    this.much, {
    this.withMountainsOnly = false,
  });

  final Ore ore;
  final DepositKind kind;
  final Abundance much;

  /// Laid only when the preset's mountains are set to more.
  final bool withMountainsOnly;
}

/// The shape of the high ground.
enum Relief {
  /// Sharp ridges across the land.
  ridges,

  /// Long low ridges with gentle slopes (the taiga).
  gentleRidges,

  /// Ridges drawn out along one axis of the world.
  axisRidges,

  /// Mountains in small patches standing alone.
  outcrops,

  /// Rounded hills and ranges.
  hills,

  /// One cone in the middle, the land falling evenly away from it.
  cone,

  /// Flat land, any mountains in a ridge along one edge.
  flat,
}

/// Everything a preset says about water at one step of the water setting.
/// Counts are for a 104 by 104 map; shares are of the land unless noted.
final class WaterSpec {
  const WaterSpec({
    this.rivers = Span.none,
    this.riverWidth = 1,
    this.streams = Span.none,
    this.springs = Span.none,
    this.lakes = Span.none,
    this.lakeCells = Span.none,
    this.lakeShare = 0,
    this.marshShare = 0,
    this.seaEdge = false,
    this.islands = Span.none,
    this.islandCells = Span.none,
    this.seaShare = 0,
    this.deltaArms = Span.none,
    this.floodShare = 0,
    this.oases = Span.none,
    this.hotSprings = Span.none,
    this.craterLake = false,
    this.saltLakes = false,
    this.snowmelt = false,
    this.chronicle = 'rivers',
  });

  /// Rivers, each run from its source down.
  final Span rivers;

  /// Width of a river in cells.
  final int riverWidth;

  /// Streams that run down from snowfields (see [snowmelt]).
  final Span streams;

  /// Springs on the plain.
  final Span springs;

  /// Lakes.
  final Span lakes;

  /// Size of one lake in cells.
  final Span lakeCells;

  /// Share of the whole map under lakes (the lakeland only).
  final double lakeShare;

  /// Share of the land that is marsh.
  final double marshShare;

  /// The sea lies along one edge of the map.
  final bool seaEdge;

  /// Islands in the sea.
  final Span islands;

  /// Size of one island in cells.
  final Span islandCells;

  /// Share of the whole map under the sea (island presets).
  final double seaShare;

  /// Arms of the river's delta.
  final Span deltaArms;

  /// Share of the land silted by the floods of the rivers.
  final double floodShare;

  /// Oases, the desert's lakes.
  final Span oases;

  /// Hot springs on the slopes.
  final Span hotSprings;

  /// A lake in the crater at the top of the land.
  final bool craterLake;

  /// The lakes are salt lakes: salt pans lie by them. Elsewhere salt lies
  /// only by the sea, and in the desert's sand.
  final bool saltLakes;

  /// Streams run down from snowfields and may sink into sand.
  final bool snowmelt;

  /// Key of the chronicle line that tells of this water: `islands`, `lakes`,
  /// `rivers`, `streams`, `springs`, `desert`, `marsh` or `delta`; see
  /// [PresetSpec.chronicleOf] for rivers and streams on a land without
  /// mountains.
  final String chronicle;

  /// This water with the given fields replaced.
  WaterSpec copyWith({
    Span? rivers,
    int? riverWidth,
    Span? streams,
    Span? springs,
    Span? lakes,
    Span? lakeCells,
    double? lakeShare,
    double? marshShare,
    bool? seaEdge,
    Span? islands,
    Span? islandCells,
    double? seaShare,
    Span? deltaArms,
    double? floodShare,
    Span? oases,
    Span? hotSprings,
    bool? craterLake,
    bool? saltLakes,
    bool? snowmelt,
    String? chronicle,
  }) {
    return WaterSpec(
      rivers: rivers ?? this.rivers,
      riverWidth: riverWidth ?? this.riverWidth,
      streams: streams ?? this.streams,
      springs: springs ?? this.springs,
      lakes: lakes ?? this.lakes,
      lakeCells: lakeCells ?? this.lakeCells,
      lakeShare: lakeShare ?? this.lakeShare,
      marshShare: marshShare ?? this.marshShare,
      seaEdge: seaEdge ?? this.seaEdge,
      islands: islands ?? this.islands,
      islandCells: islandCells ?? this.islandCells,
      seaShare: seaShare ?? this.seaShare,
      deltaArms: deltaArms ?? this.deltaArms,
      floodShare: floodShare ?? this.floodShare,
      oases: oases ?? this.oases,
      hotSprings: hotSprings ?? this.hotSprings,
      craterLake: craterLake ?? this.craterLake,
      saltLakes: saltLakes ?? this.saltLakes,
      snowmelt: snowmelt ?? this.snowmelt,
      chronicle: chronicle ?? this.chronicle,
    );
  }
}

/// A preset's numbers: the middle of the preset and how its three settings
/// (water, forest, mountains) move it.
final class PresetSpec {
  const PresetSpec({
    required this.water,
    required this.forest,
    required this.trees,
    this.lessTrees,
    this.moreTrees,
    this.waterside = const {},
    this.treesBelow,
    this.spruceFrom,
    this.berries = 0,
    this.berriesOnLand = false,
    this.shrubLand = 0,
    this.reedLand = 0,
    required this.mountains,
    required this.maxHeight,
    required this.relief,
    this.moreRelief,
    required this.snowFrom,
    this.rock = 0,
    this.moreRock,
    this.sand = 0,
    this.ash = 0,
    required this.deposits,
    this.alwaysFire = false,
  });

  final Levels<WaterSpec> water;

  /// Share of the land without mountains that carries trees.
  final Levels<double> forest;

  /// Percent of each species among the trees; adds up to 100.
  final Map<Tree, int> trees;

  /// The mix when the forest is set to less, if it is not [trees]: the
  /// delta without its palms.
  final Map<Tree, int>? lessTrees;

  /// The mix when the forest is set to more, if it is not [trees]: the
  /// tundra's forest-tundra of larch, the delta's palm groves.
  final Map<Tree, int>? moreTrees;

  /// Species of the mix that stand by the water in this preset besides
  /// those that do everywhere ([Tree.byWater]): the broadleaf's alder, the
  /// savanna's palm.
  final Set<Tree> waterside;

  /// Trees stand only below this height step; null for no limit.
  final int? treesBelow;

  /// The height step at and above which spruce and fir take the forest
  /// before any other species, spilling lower only once it is theirs: the
  /// midlands' spruce above step 3. Null where they only take the highest
  /// patches first.
  final int? spruceFrom;

  /// Share of forest cells that carry berries; of the whole land where
  /// [berriesOnLand] says so.
  final double berries;

  /// Whether [berries] is a share of the land rather than of the forest:
  /// the tundra's berries cover its open land.
  final bool berriesOnLand;

  /// Share of the land under scrub apart from the trees (steppe, desert).
  final double shrubLand;

  /// Share of the land under reeds by the water apart from the trees.
  final double reedLand;

  /// Share of the land that is mountain (height step 4 and up).
  final Levels<double> mountains;

  /// The highest height step.
  final Levels<int> maxHeight;

  /// The shape of the high ground.
  final Relief relief;

  /// The shape of the high ground when the mountains are set to more, if it
  /// is not [relief]: the jungle's volcanic cone.
  final Relief? moreRelief;

  /// The height step snow lies from; 8 means no snow.
  final int snowFrom;

  /// Share of the land that is bare rock.
  final double rock;

  /// Share of the land that is bare rock when the mountains are set to
  /// more, if it is not [rock]: the hills "with stone" of the steppe, the
  /// lakeland and the marsh.
  final double? moreRock;

  /// Share of the land that is sand.
  final double sand;

  /// Share of the land that is volcanic ash.
  final double ash;

  /// The deposits the preset lays, one entry for each kind.
  final List<DepositSpec> deposits;

  /// Fire is there whatever the fire switch says (the volcano).
  final bool alwaysFire;

  /// The mix of species when the forest is set to [forest].
  Map<Tree, int> treesOf(Amount forest) => switch (forest) {
    Amount.less => lessTrees ?? trees,
    Amount.usual => trees,
    Amount.more => moreTrees ?? trees,
  };

  /// Key of the chronicle line that tells of the water at [water] with the
  /// mountains at [mountains]: the water's [WaterSpec.chronicle], but where
  /// the land has no mountains for the water to come down from, `rivers`
  /// become `riversToSea` by a sea along an edge and `riversToEdge`
  /// elsewhere, and `streams` become `streamsOverLand`.
  String chronicleOf(Amount water, Amount mountains) {
    final spec = this.water.of(water);
    if (this.mountains.of(mountains) > 0) return spec.chronicle;
    return switch (spec.chronicle) {
      'rivers' => spec.seaEdge ? 'riversToSea' : 'riversToEdge',
      'streams' => 'streamsOverLand',
      final key => key,
    };
  }

  /// The share of bare rock when the mountains are set to [mountains].
  double rockOf(Amount mountains) =>
      mountains == Amount.more ? moreRock ?? rock : rock;
}

Levels<WaterSpec> _water(
  WaterSpec usual,
  WaterSpec Function(WaterSpec) less,
  WaterSpec Function(WaterSpec) more,
) => Levels(less(usual), usual, more(usual));

const _vein = DepositKind.vein;
const _outcrop = DepositKind.outcrop;
const _bog = DepositKind.bog;
const _placer = DepositKind.placer;
const _rare = Abundance.rare;
const _medium = Abundance.medium;
const _many = Abundance.many;

/// The numbers of every preset, from the design record
/// `2026-10-26-world-presets-design.md`.
final Map<Preset, PresetSpec> presetSpecs = {
  // 1. Taiga.
  Preset.taiga: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(3, 4),
        streams: Span(6, 8),
        lakes: Span(4, 6),
        lakeCells: Span(15, 40),
        marshShare: 0.04,
      ),
      (w) => w.copyWith(rivers: const Span(2, 2), marshShare: 0),
      (w) => w.copyWith(rivers: const Span(5, 5), marshShare: 0.08),
    ),
    forest: const Levels(0.8, 0.9, 0.97),
    trees: const {
      Tree.spruce: 45,
      Tree.pine: 30,
      Tree.larch: 15,
      Tree.birch: 10,
    },
    berries: 0.10,
    mountains: const Levels(0, 0.06, 0.06),
    maxHeight: const Levels(3, 5, 6),
    relief: Relief.gentleRidges,
    snowFrom: 5,
    rock: 0.03,
    sand: 0.01,
    deposits: const [
      DepositSpec(Ore.iron, _bog, _many),
      DepositSpec(Ore.iron, _vein, _medium),
      DepositSpec(Ore.copper, _vein, _rare),
      DepositSpec(Ore.gold, _placer, _rare),
    ],
  ),
  // 2. Jungle. «Other broadleaf» 10 % is kapok, so kapok stands at 25.
  Preset.jungle: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(2, 2),
        riverWidth: 2,
        streams: Span(4, 6),
        lakes: Span(2, 3),
        lakeCells: Span(8, 20),
        marshShare: 0.03,
      ),
      (w) => w.copyWith(rivers: const Span(1, 1)),
      (w) => w.copyWith(rivers: const Span(3, 3), floodShare: 0.05),
    ),
    forest: const Levels(0.85, 0.95, 0.99),
    trees: const {
      Tree.kapok: 25,
      Tree.breadfruit: 15,
      Tree.mango: 15,
      Tree.banana: 20,
      Tree.bamboo: 15,
      Tree.coconutPalm: 10,
    },
    berries: 0.33,
    mountains: const Levels(0, 0.04, 0.06),
    maxHeight: const Levels(3, 5, 7),
    relief: Relief.outcrops,
    moreRelief: Relief.cone,
    snowFrom: 8,
    rock: 0.02,
    deposits: const [
      DepositSpec(Ore.iron, DepositKind.laterite, _many),
      DepositSpec(Ore.tin, _placer, _medium),
      DepositSpec(Ore.copper, _vein, _rare),
      DepositSpec(Ore.gold, _placer, _rare),
    ],
  ),
  // 3. Highlands.
  Preset.highlands: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(1, 1),
        streams: Span(8, 12),
        lakes: Span(3, 5),
        lakeCells: Span(10, 30),
        snowmelt: true,
        chronicle: 'streams',
      ),
      (w) => w.copyWith(rivers: Span.none),
      (w) => w.copyWith(rivers: const Span(2, 2)),
    ),
    forest: const Levels(0.10, 0.25, 0.40),
    trees: const {Tree.spruce: 50, Tree.fir: 30, Tree.birch: 20},
    treesBelow: 3,
    berries: 0.05,
    mountains: const Levels(0.30, 0.45, 0.60),
    maxHeight: const Levels(6, 7, 7),
    relief: Relief.ridges,
    snowFrom: 5,
    rock: 0.20,
    deposits: const [
      DepositSpec(Ore.copper, _vein, _many),
      DepositSpec(Ore.tin, _vein, _many),
      DepositSpec(Ore.iron, _vein, _many),
      DepositSpec(Ore.copper, _outcrop, _medium),
      DepositSpec(Ore.gold, _placer, _medium),
      DepositSpec(Ore.silver, _vein, _rare),
      DepositSpec(Ore.salt, _vein, _rare),
    ],
  ),
  // 4. Midlands.
  Preset.midlands: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(2, 3),
        streams: Span(6, 8),
        springs: Span(8, 10),
        lakes: Span(2, 3),
        lakeCells: Span(10, 30),
      ),
      // Streams and springs without rivers.
      (w) => w.copyWith(rivers: Span.none, chronicle: 'streams'),
      (w) => w.copyWith(rivers: const Span(4, 4)),
    ),
    forest: const Levels(0.45, 0.65, 0.85),
    trees: const {
      Tree.oak: 25,
      Tree.beech: 25,
      Tree.spruce: 25,
      Tree.linden: 10,
      Tree.hazel: 10,
      Tree.wildApple: 5,
    },
    // «Ель 25 % (выше ступени 3)».
    spruceFrom: 3,
    berries: 0.10,
    mountains: const Levels(0.15, 0.25, 0.35),
    maxHeight: const Levels(5, 6, 7),
    relief: Relief.hills,
    snowFrom: 7,
    rock: 0.10,
    deposits: const [
      DepositSpec(Ore.copper, _vein, _many),
      DepositSpec(Ore.iron, _vein, _medium),
      DepositSpec(Ore.silver, _vein, _medium),
      DepositSpec(Ore.tin, _placer, _rare),
      DepositSpec(Ore.gold, _placer, _rare),
    ],
  ),
  // 5. Steppe. Trees only by the rivers.
  Preset.steppe: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(1, 2),
        lakes: Span(3, 5),
        lakeCells: Span(5, 20),
        saltLakes: true,
      ),
      (w) => w.copyWith(rivers: const Span(1, 1)),
      (w) => w.copyWith(rivers: const Span(3, 3), floodShare: 0.05),
    ),
    forest: const Levels(0, 0.04, 0.15),
    trees: const {
      Tree.willow: 40,
      Tree.alder: 30,
      Tree.wildApple: 15,
      Tree.hazel: 15,
    },
    shrubLand: 0.03,
    mountains: const Levels.same(0),
    maxHeight: const Levels(1, 2, 3),
    relief: Relief.hills,
    snowFrom: 8,
    rock: 0.01,
    // «Холмы до 3 с камнем»: the design gives no share; four times the
    // outcrops of the gullies.
    moreRock: 0.04,
    deposits: const [
      DepositSpec(Ore.copper, _outcrop, _medium),
      DepositSpec(Ore.tin, _placer, _rare),
      DepositSpec(Ore.gold, _placer, _rare),
      DepositSpec(Ore.salt, DepositKind.pan, _medium),
    ],
  ),
  // 6. Desert. Trees only in the oases.
  Preset.desert: PresetSpec(
    water: _water(
      const WaterSpec(
        // With the mountains set to less there is no snow, and so no streams.
        streams: Span(2, 4),
        springs: Span(1, 1),
        // The desert's lakes are its oases (see `oases`): it has no other.
        oases: Span(1, 2),
        snowmelt: true,
        chronicle: 'desert',
      ),
      (w) => w.copyWith(oases: Span.none),
      (w) => w.copyWith(
        springs: const Span(3, 3),
        oases: const Span(3, 3),
        chronicle: 'springs',
      ),
    ),
    forest: const Levels(0, 0.02, 0.04),
    trees: const {Tree.datePalm: 70, Tree.acacia: 20, Tree.fig: 10},
    shrubLand: 0.03,
    mountains: const Levels(0, 0.12, 0.25),
    maxHeight: const Levels(3, 6, 7),
    relief: Relief.ridges,
    // The design keeps snow on the high ridges, the source of the desert's
    // streams; its ridges reach step 6 at the usual mountains, so the snow
    // lies from there.
    snowFrom: 6,
    rock: 0.25,
    sand: 0.40,
    deposits: const [
      DepositSpec(Ore.copper, _outcrop, _medium),
      DepositSpec(Ore.copper, _vein, _medium),
      DepositSpec(Ore.iron, _vein, _medium),
      DepositSpec(Ore.gold, _vein, _medium),
      DepositSpec(Ore.tin, _vein, _rare),
      DepositSpec(Ore.salt, DepositKind.pan, _many),
    ],
  ),
  // 7. Lakeland.
  Preset.lakeland: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(2, 3),
        lakes: Span(25, 40),
        lakeCells: Span(10, 300),
        lakeShare: 0.30,
        chronicle: 'lakes',
      ),
      (w) => w.copyWith(lakeShare: 0.20),
      (w) => w.copyWith(lakeShare: 0.40),
    ),
    forest: const Levels(0.40, 0.60, 0.80),
    trees: const {
      Tree.pine: 35,
      Tree.birch: 25,
      Tree.spruce: 20,
      Tree.alder: 10,
      Tree.willow: 10,
    },
    berries: 0.15,
    mountains: const Levels(0, 0.05, 0.05),
    maxHeight: const Levels(3, 4, 5),
    relief: Relief.axisRidges,
    snowFrom: 7,
    rock: 0.12,
    // «Гряды до 5 и 10 % камня».
    moreRock: 0.10,
    deposits: const [
      DepositSpec(Ore.iron, _bog, _many),
      DepositSpec(Ore.iron, _vein, _medium),
      DepositSpec(Ore.copper, _vein, _rare),
    ],
  ),
  // 8. Tundra. The sea lies along one edge.
  Preset.tundra: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(2, 2),
        lakes: Span(15, 25),
        lakeCells: Span(5, 30),
        marshShare: 0.15,
        seaEdge: true,
        chronicle: 'lakes',
      ),
      (w) => w.copyWith(seaEdge: false),
      (w) => w.copyWith(marshShare: 0.25),
    ),
    forest: const Levels(0, 0.03, 0.15),
    trees: const {Tree.dwarfBirch: 80, Tree.willow: 20},
    // «Лесотундра 15 % (лиственница)»: the larch takes what the forest
    // gains over the usual 3 %, the bushes keep theirs.
    moreTrees: const {Tree.larch: 80, Tree.dwarfBirch: 16, Tree.willow: 4},
    // «Морошка, брусника, клюква на 20 % суши».
    berries: 0.20,
    berriesOnLand: true,
    mountains: const Levels(0, 0.05, 0.10),
    maxHeight: const Levels(3, 4, 6),
    relief: Relief.ridges,
    snowFrom: 3,
    rock: 0.08,
    deposits: const [
      DepositSpec(Ore.copper, _outcrop, _rare),
      DepositSpec(Ore.iron, DepositKind.meteorite, _rare),
      DepositSpec(Ore.iron, _bog, _rare),
    ],
  ),
  // 9. Broadleaf forest. Maple stands as beech: beech 15 + 10.
  Preset.broadleaf: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(2, 3),
        streams: Span(6, 8),
        lakes: Span(3, 4),
        lakeCells: Span(20, 60),
      ),
      (w) => w.copyWith(rivers: Span.none, chronicle: 'streams'),
      (w) => w.copyWith(rivers: const Span(4, 4)),
    ),
    forest: const Levels(0.50, 0.70, 0.92),
    trees: const {
      Tree.oak: 30,
      Tree.linden: 20,
      Tree.beech: 25,
      Tree.wildApple: 10,
      Tree.hazel: 10,
      Tree.alder: 5,
    },
    // «Ольха 5 % у воды».
    waterside: const {Tree.alder},
    berries: 0.10,
    mountains: const Levels(0, 0.06, 0.15),
    maxHeight: const Levels(3, 4, 5),
    relief: Relief.hills,
    snowFrom: 7,
    rock: 0.04,
    deposits: const [
      DepositSpec(Ore.iron, _bog, _medium),
      DepositSpec(Ore.iron, _vein, _medium),
      DepositSpec(Ore.copper, _vein, _medium),
      DepositSpec(Ore.tin, _placer, _rare),
    ],
  ),
  // 10. Savanna. The palm by the water is a date palm.
  Preset.savanna: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(1, 2),
        lakes: Span(4, 6),
        lakeCells: Span(5, 20),
      ),
      (w) => w.copyWith(rivers: const Span(1, 1)),
      (w) => w.copyWith(rivers: const Span(3, 3), marshShare: 0.03),
    ),
    forest: const Levels(0.05, 0.12, 0.25),
    trees: const {
      Tree.acacia: 60,
      Tree.baobab: 15,
      Tree.fig: 10,
      Tree.datePalm: 15,
    },
    // «Пальма у воды 15 %».
    waterside: const {Tree.datePalm},
    mountains: const Levels(0, 0.04, 0.10),
    maxHeight: const Levels(3, 4, 4),
    relief: Relief.outcrops,
    snowFrom: 8,
    rock: 0.05,
    deposits: const [
      DepositSpec(Ore.iron, DepositKind.laterite, _many),
      DepositSpec(Ore.copper, _vein, _medium),
      DepositSpec(Ore.gold, _placer, _rare),
    ],
  ),
  // 11. Marsh.
  Preset.marsh: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(2, 2),
        lakes: Span(8, 12),
        lakeCells: Span(5, 30),
        marshShare: 0.35,
        chronicle: 'marsh',
      ),
      (w) => w.copyWith(marshShare: 0.20),
      (w) => w.copyWith(marshShare: 0.50),
    ),
    forest: const Levels(0.30, 0.45, 0.60),
    trees: const {
      Tree.alder: 35,
      Tree.willow: 25,
      Tree.pine: 25,
      Tree.birch: 15,
    },
    berries: 0.20,
    reedLand: 0.05,
    mountains: const Levels.same(0),
    maxHeight: const Levels(1, 2, 3),
    relief: Relief.hills,
    snowFrom: 7,
    rock: 0.01,
    // «Гривы до 3 с камнем», as the steppe's hills.
    moreRock: 0.04,
    deposits: const [DepositSpec(Ore.iron, _bog, _many)],
  ),
  // 12. Archipelago.
  Preset.archipelago: PresetSpec(
    water: _water(
      const WaterSpec(
        streams: Span(2, 4),
        springs: Span(1, 1),
        islands: Span(6, 10),
        islandCells: Span(30, 800),
        seaShare: 0.55,
        chronicle: 'islands',
      ),
      (w) => w.copyWith(seaShare: 0.40, islands: const Span(4, 6)),
      (w) => w.copyWith(seaShare: 0.70, islands: const Span(10, 16)),
    ),
    forest: const Levels(0.30, 0.50, 0.75),
    trees: const {
      Tree.pine: 30,
      Tree.cypress: 15,
      Tree.olive: 15,
      Tree.fig: 10,
      Tree.coconutPalm: 15,
      Tree.shrub: 15,
    },
    mountains: const Levels(0, 0.10, 0.20),
    maxHeight: const Levels(3, 6, 7),
    relief: Relief.hills,
    snowFrom: 7,
    rock: 0.10,
    sand: 0.05,
    deposits: const [
      DepositSpec(Ore.copper, _vein, _medium),
      DepositSpec(Ore.tin, _vein, _medium),
      DepositSpec(Ore.iron, _vein, _medium),
      DepositSpec(Ore.silver, _vein, _rare),
      DepositSpec(Ore.iron, DepositKind.ironSand, _rare),
    ],
  ),
  // 13. Dry subtropics. The stone oak stands as oak.
  Preset.drySubtropics: PresetSpec(
    water: _water(
      const WaterSpec(rivers: Span(1, 2), springs: Span(4, 6), seaEdge: true),
      (w) => w.copyWith(rivers: Span.none, chronicle: 'springs'),
      (w) => w.copyWith(
        rivers: const Span(2, 2),
        lakes: const Span(1, 1),
        lakeCells: const Span(20, 60),
      ),
    ),
    forest: const Levels(0.15, 0.30, 0.50),
    trees: const {
      Tree.olive: 30,
      Tree.cypress: 20,
      Tree.fig: 15,
      Tree.oak: 20,
      Tree.wildGrape: 15,
    },
    mountains: const Levels(0, 0.20, 0.35),
    maxHeight: const Levels(3, 5, 6),
    relief: Relief.hills,
    snowFrom: 7,
    rock: 0.20,
    deposits: const [
      DepositSpec(Ore.copper, _vein, _many),
      DepositSpec(Ore.silver, _vein, _medium),
      DepositSpec(Ore.tin, _vein, _medium),
      DepositSpec(Ore.iron, _vein, _rare),
      DepositSpec(Ore.gold, _placer, _rare),
      DepositSpec(Ore.marble, _outcrop, _medium),
      DepositSpec(Ore.salt, DepositKind.pan, _medium),
    ],
  ),
  // 14. River delta. Ore only on the ridge that "more" mountains raise.
  Preset.delta: PresetSpec(
    water: _water(
      const WaterSpec(
        rivers: Span(1, 1),
        riverWidth: 3,
        deltaArms: Span(4, 6),
        floodShare: 0.10,
        seaEdge: true,
        chronicle: 'delta',
      ),
      (w) => w.copyWith(deltaArms: const Span(1, 1)),
      (w) => w.copyWith(deltaArms: const Span(8, 8), marshShare: 0.05),
    ),
    forest: const Levels(0.02, 0.10, 0.20),
    trees: const {
      Tree.datePalm: 40,
      Tree.willow: 30,
      Tree.fig: 15,
      Tree.acacia: 15,
    },
    // «Без пальм»: the rest keep their proportions.
    lessTrees: const {Tree.willow: 50, Tree.fig: 25, Tree.acacia: 25},
    // «Пальмовые рощи 20 %»: the palms take what the forest gains over the
    // usual 10 %.
    moreTrees: const {
      Tree.datePalm: 70,
      Tree.willow: 15,
      Tree.fig: 8,
      Tree.acacia: 7,
    },
    reedLand: 0.15,
    mountains: const Levels(0, 0, 0.03),
    maxHeight: const Levels(1, 1, 5),
    relief: Relief.flat,
    snowFrom: 8,
    deposits: const [
      DepositSpec(Ore.salt, DepositKind.pan, _medium),
      DepositSpec(Ore.copper, _vein, _rare, withMountainsOnly: true),
      DepositSpec(Ore.iron, _vein, _rare, withMountainsOnly: true),
    ],
  ),
  // 15. Volcanic island.
  Preset.volcanicIsland: PresetSpec(
    water: _water(
      const WaterSpec(
        streams: Span(6, 10),
        islands: Span(1, 1),
        // The island stands round in a wide sea (owner, 2026-10-28).
        // A narrow page fits a smaller circle, leaving more sea.
        seaShare: 0.65,
        hotSprings: Span(2, 3),
        craterLake: true,
        chronicle: 'islands',
      ),
      (w) => w.copyWith(craterLake: false),
      (w) => w.copyWith(streams: const Span(8, 12), marshShare: 0.03),
    ),
    forest: const Levels(0.50, 0.70, 0.90),
    trees: const {
      Tree.breadfruit: 25,
      Tree.coconutPalm: 20,
      Tree.banana: 20,
      Tree.kapok: 20,
      Tree.bamboo: 15,
    },
    treesBelow: 4,
    mountains: const Levels(0.12, 0.20, 0.25),
    maxHeight: const Levels(5, 7, 7),
    relief: Relief.cone,
    snowFrom: 7,
    rock: 0.15,
    // The black beaches the iron sand lies on («железный песок на чёрных
    // пляжах»); the design gives no share.
    sand: 0.03,
    ash: 0.10,
    alwaysFire: true,
    deposits: const [
      DepositSpec(Ore.obsidian, _outcrop, _many),
      DepositSpec(Ore.iron, DepositKind.ironSand, _medium),
      DepositSpec(Ore.sulfur, _outcrop, _medium),
      DepositSpec(Ore.copper, _vein, _rare),
      DepositSpec(Ore.gold, _vein, _rare),
    ],
  ),
};
