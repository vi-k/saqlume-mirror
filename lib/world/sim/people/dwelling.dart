/// What holds up the hides of a dwelling.
enum Frame {
  /// Poles cut from a tree or a bush near the camp: a hut.
  poles,

  /// The bones and tusks of big game, where no wood stands near.
  bones,

  /// Stone broken at a quarry, under a roof of poles or a hide
  /// ([Dwelling.poleRoof]): a house of stone that stands long after its
  /// tribe left it (`People.stoneYears`).
  stone,
}

/// A dwelling at a camp: a hut of poles, a dwelling of bone under hides,
/// or a house of stone, roofing `People.hutPeople` people of the tribe that built it.
final class Dwelling {
  Dwelling({
    required this.cell,
    required this.tribe,
    required this.frame,
    this.done = 0,
    required this.builtYear,
    this.leftYear,
    this.lived = 0,
    this.poleRoof = false,
  });

  /// Reads a dwelling written by [toJson]; null for one of a frame not
  /// known now.
  static Dwelling? fromJson(Map<String, Object?> json) {
    final frame = Frame.values.asNameMap()[json['frame']];
    if (frame == null) return null;
    return Dwelling(
      cell: json['cell']! as int,
      tribe: json['tribe']! as int,
      frame: frame,
      done: (json['done'] as num?)?.toDouble() ?? 1,
      builtYear: json['built']! as int,
      leftYear: json['left'] as int?,
      lived: (json['lived'] as num?)?.toDouble() ?? 0,
      poleRoof: json['roof'] == 'poles',
    );
  }

  /// The cell of the camp it stands at.
  final int cell;

  /// The id of the tribe that built it (`Tribe.id`).
  final int tribe;

  /// What holds it up: a hut begun of poles is finished in bone when the
  /// wood near the camp is gone.
  Frame frame;

  /// How much of it is built, from 0, begun, to 1, standing.
  double done;

  /// The year of the world it was begun in.
  final int builtYear;

  /// The year of the world its tribe left its camp or died in; null while
  /// the tribe lives at the camp. A dwelling left `People.hutYears` falls.
  int? leftYear;

  /// The seconds its tribe stood at its camp, not walking to it nor on a
  /// move by stages, while it stood whole: the life in it that makes the
  /// camp a settlement (`People.settleYears`).
  double lived;

  /// Whether a house of stone is roofed with poles, fetched from the wood
  /// after its walls (`People.stoneRoofTrips`), and not with a hide. A
  /// house written before roofs of poles were reads as roofed with hide:
  /// it paid one.
  bool poleRoof;

  /// Whether it is built whole and roofs people.
  bool get standing => done >= 1;

  Map<String, Object?> toJson() => {
    'cell': cell,
    'tribe': tribe,
    'frame': frame.name,
    'done': done,
    'built': builtYear,
    'left': ?leftYear,
    if (lived > 0) 'lived': lived,
    if (poleRoof) 'roof': 'poles',
  };
}
