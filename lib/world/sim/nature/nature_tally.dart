import 'species.dart';

/// The quiet counters of a world's nature: what happens that the chronicle
/// does not tell, counted from when the counters were made.
///
/// Not written to disk: only the acceptance runs, which keep one world in
/// one process, read them; [thisYear] alone is written, for the chronicle.
/// Each map counts by kind; a kind never counted is missing from it.
final class NatureTally {
  /// What the chronicle hears of at the end of this year.
  final NatureYear thisYear = NatureYear();

  /// Hunters dead of hunger.
  final Map<Species, int> starved = {};

  /// Animals dead of crowding, where more lived than the land feeds.
  final Map<Species, int> sick = {};

  /// Packs that split because their prey did not feed them all.
  final Map<Species, int> splits = {};

  /// Animals that went off over the edge of the map, or were lost to the
  /// land with no way to it.
  final Map<Species, int> leftOverEdge = {};

  /// Animals that set off to look for water when no bank was left to
  /// reach.
  final Map<Species, int> leftForWater = {};

  /// Animals that set off when people had taken all their ground.
  final Map<Species, int> leftForLand = {};

  /// Prey caught, by the kind of the hunter.
  final Map<Species, int> kills = {};

  /// Animals people took, small game and big alike, by the kind taken.
  final Map<Species, int> byPeople = {};

  /// Grown trees that sickened and dried where more wood stood round them
  /// than at the start.
  int sickTrees = 0;

  /// Trees burnt in fires.
  int burntTrees = 0;

  /// Of [burntTrees], those burnt in fires a hearth set alight
  /// (`FireCause.hearth`), and how many such fires were lit.
  int hearthTrees = 0, hearthFires = 0;

  /// Animals that died in fires.
  int burntAnimals = 0;

  /// Adds [n] to kind [s] in [counter], one of the maps above.
  static void count(Map<Species, int> counter, Species s, [int n = 1]) {
    counter[s] = (counter[s] ?? 0) + n;
  }
}

/// What the chronicle hears of at the end of a year: the animals and trees
/// lost since the last year ended, as the sketch's yearly notes counted
/// them. Unlike the rest of [NatureTally] it is written with nature
/// ([toJson]), so a world read back tells the same year.
final class NatureYear {
  /// Animals dead of crowding.
  final Map<Species, int> sick = {};

  /// Hunters dead of hunger.
  final Map<Species, int> starved = {};

  /// Animals that set off to look for water.
  final Map<Species, int> leftForWater = {};

  /// Animals that set off when people had taken all their ground.
  final Map<Species, int> leftForLand = {};

  /// Grown trees that sickened and dried in a too thick forest.
  int sickTrees = 0;

  Map<String, Map<Species, int>> get _maps => {
    'sick': sick,
    'starved': starved,
    'leftForWater': leftForWater,
    'leftForLand': leftForLand,
  };

  /// Reads the counts [toJson] wrote into this year's: each kind written
  /// and [sickTrees] take the written count, kinds not written keep their
  /// own. Bad input may throw any error.
  void read(Map<String, Object?> json) {
    for (final MapEntry(:key, value: map) in _maps.entries) {
      final counts = json[key]! as Map<String, Object?>;
      for (final MapEntry(:key, :value) in counts.entries) {
        map[Species.values.byName(key)] = value! as int;
      }
    }
    sickTrees = json['sickTrees']! as int;
  }

  /// Whether nothing is counted yet.
  bool get isEmpty =>
      sickTrees == 0 && _maps.values.every((map) => map.isEmpty);

  /// Starts the next year from nothing.
  void clear() {
    for (final map in _maps.values) {
      map.clear();
    }
    sickTrees = 0;
  }

  Map<String, Object?> toJson() => {
    for (final MapEntry(:key, value: map) in _maps.entries)
      key: {for (final e in map.entries) e.key.name: e.value},
    'sickTrees': sickTrees,
  };
}
