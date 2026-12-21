/// The key of a routine: its address in place of a number, written
/// `@whats-new` and naming its folder `.tracker/routines/<key>/`. The helper
/// holds it to the same rules (`RoutineKey.swift`); both sides read them from
/// `protocol/fixtures/routine-keys.json`.
library;

import 'package:saqlume/tracker/tracker_slug.dart';

const routineKeyShortest = 2;
const routineKeyLongest = 40;

/// Words written after `@` in another sense: agents and mentions of chats and
/// prompts, and the words of the tracker's own addresses and kinds.
const routineKeyReserved = {
  'claude',
  'codex',
  'agy',
  'here',
  'all',
  'everyone',
  'epic',
  'routine',
  'periodic',
  'release',
  'task',
};

enum RoutineKeyProblem {
  /// Not lowercase Latin letters and digits in dashed words starting with a
  /// letter, or not 2 to 40 characters.
  bad,
  reserved,
}

final _wellFormed = RegExp(r'^[a-z][a-z0-9]*(-[a-z0-9]+)*$');

/// What is wrong with [text] as a key, null when it is one.
RoutineKeyProblem? routineKeyProblem(String text) {
  if (text.length < routineKeyShortest ||
      text.length > routineKeyLongest ||
      !_wellFormed.hasMatch(text)) {
    return RoutineKeyProblem.bad;
  }
  return routineKeyReserved.contains(text) ? RoutineKeyProblem.reserved : null;
}

final _letter = RegExp('[a-z]');

/// The start of a key from [title]: its slug with what comes before the
/// first letter cut off; "" when nothing is left. It may still be too short
/// or reserved.
String routineKeyStem(String title) {
  final slug = trackerSlug(title);
  final letter = slug.indexOf(_letter);
  return letter < 0 ? '' : slug.substring(letter);
}
