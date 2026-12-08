import 'person.dart';

/// What came of the lives of people, counted while the world runs and not
/// written: the cases and the measures read it.
final class LifeTally {
  /// How many were born.
  var born = 0;

  /// How many died of old age, past their [Person.life].
  var old = 0;

  /// How many died of illness in a year, and how many of them children.
  var ill = 0, illChildren = 0;

  /// How many died in fire or lava, and how many were lost when the land
  /// under them changed.
  var burnt = 0, lost = 0;

  /// Of [burnt], those who died in a fire a hearth set alight, and those
  /// who died in glowing lava where nothing burnt.
  var burntByHearth = 0, burntByLava = 0;

  /// How many died of thirst.
  var thirst = 0;

  /// How many times the tribe moved its camp, and how many of the moves
  /// went to the chronicle (`People.step`).
  var moves = 0, toldMoves = 0;

  /// How many times a tribe split (`People.year`).
  var splits = 0;
}
