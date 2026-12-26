import 'other_copy.dart';

/// The line the window types to start a routine's run in a terminal (task
/// 522): the helper's `saqlume-run`, by its full path — a shell started
/// before the helper laid it out has no variable for it — as the keeper of
/// the run at [address], saying its own words in [language].
String routineLine({
  required String keeper,
  required String language,
  required String address,
}) => '${shellWord(keeper)} --terminal=$language $address';

final _routineLine = RegExp(r"^\s*'.*/saqlume-run' --terminal=");

/// Whether [command] is a [routineLine]: the window's own, which the
/// project's book of commands leaves out. A run is started once, and its
/// line called back starts nothing.
bool isRoutineLine(String command) => _routineLine.hasMatch(command);
