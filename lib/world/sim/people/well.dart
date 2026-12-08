import '../world_land.dart';
import '../world_random.dart';

/// What a pit dug for a well came to.
enum Pit {
  /// Being dug, or left half dug: [Well.work] is the work in it.
  digging,

  /// Dug to its depth and found water: a well people drink at.
  water,

  /// Dug to its depth and found none: never dug again.
  dry,
}

/// A pit dug for a well on [cell] of the people's land.
///
/// The work in it stays with it: a tribe that moves away leaves it half
/// dug, and any tribe that takes it up digs on from there.
final class Well {
  Well({
    required this.cell,
    required this.tribe,
    this.work = 0,
    this.state = Pit.digging,
    this.year,
  });

  /// The cell the pit is dug on.
  final int cell;

  /// The id of the tribe that dug it last.
  int tribe;

  /// The seconds of a grown one's work in it.
  double work;

  /// What it came to.
  Pit state;

  /// The year of the world it was dug to its depth in; null while it is
  /// not.
  int? year;

  /// The odds of water under a cell of the people's land, by its height:
  /// the higher the land, the deeper and rarer the water.
  static const waterChance = [0.8, 0.6, 0.4, 0.2];

  /// Whether water lies under [cell], [height] high, of the world of
  /// [seed]: known from the world's making, found by people only when
  /// they dig it out. Drawn from [seed] and [cell] alone, by a generator
  /// of its own, so a cell always answers the same and the world's
  /// [WorldRandom]s are not touched. None under land higher than people
  /// walk.
  static bool waterUnder(int seed, int cell, int height) {
    if (height < 0 || height >= waterChance.length) return false;
    final r = WorldRandom((seed * 0x9E3779B1 + cell) & 0xFFFFFFFF);
    return r.next() < waterChance[height];
  }

  /// Whether a pit may be dug in [ground] with a stick sharpened on
  /// stone: earth, sand, silt or ash, not rock nor mountain.
  static bool diggable(Ground ground) => switch (ground) {
    Ground.meadow || Ground.sand || Ground.silt || Ground.ash => true,
    Ground.rock || Ground.mountain || Ground.earthHill => false,
  };

  /// Reads a pit written by [toJson]; null for one of a state not known.
  static Well? fromJson(Map<String, Object?> json) {
    final state = Pit.values.asNameMap()[json['state']];
    if (state == null) return null;
    return Well(
      cell: json['cell']! as int,
      tribe: json['tribe']! as int,
      work: (json['work'] as num?)?.toDouble() ?? 0,
      state: state,
      year: json['year'] as int?,
    );
  }

  Map<String, Object?> toJson() => {
    'cell': cell,
    'tribe': tribe,
    if (work > 0) 'work': work,
    'state': state.name,
    'year': ?year,
  };
}
