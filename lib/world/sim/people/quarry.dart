import '../world_land.dart';

/// A quarry on [cell] of the land: rock or a mountain people break stone
/// from.
///
/// It belongs to no tribe: any tribe whose camp it lies near quarries it.
/// The land is not changed by it. Once [taken] comes to
/// `People.quarryDepth` the cell is worked out and the quarry goes on to
/// the rock beside it (`People.workOut`).
final class Quarry {
  Quarry({required this.cell, this.taken = 0, this.work = 0});

  /// Reads a quarry written by [toJson].
  factory Quarry.fromJson(Map<String, Object?> json) => Quarry(
    cell: json['cell']! as int,
    taken: (json['taken'] as num?)?.toDouble() ?? 0,
    work: (json['work'] as num?)?.toDouble() ?? 0,
  );

  /// The cell being quarried.
  int cell;

  /// The stone taken from [cell].
  double taken;

  /// The seconds of a grown one's work towards the next load of stone.
  double work;

  /// Whether stone was broken here: a load [taken] or work towards one.
  /// A quarry not begun is only the place chosen for it, and is neither
  /// drawn nor told.
  bool get begun => taken > 0 || work > 0;

  /// Whether stone is broken from [ground]: rock or a mountain.
  static bool breakable(Ground ground) =>
      ground == Ground.rock || ground == Ground.mountain;

  Map<String, Object?> toJson() => {
    'cell': cell,
    if (taken > 0) 'taken': taken,
    if (work > 0) 'work': work,
  };
}
