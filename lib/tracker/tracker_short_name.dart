import 'package:flutter/widgets.dart' show StringCharacters;

/// The most signs of a project's short name.
const trackerShortNameLength = 20;

/// Whether [name] does for a project's short name (task 533): a letter of any
/// alphabet, then letters, digits, `_` and `-`, twenty signs at most, a sign
/// being what is seen as one. The helper holds `workflow.md` to the same rule
/// (`TrackerSessionNaming.isShortName`), and both to
/// `protocol/fixtures/tracker-short-names.json`.
bool trackerShortNameFits(String name) =>
    _shape.hasMatch(name) &&
    !_unseen.hasMatch(name) &&
    name.characters.length <= trackerShortNameLength;

final _shape = RegExp(r'^\p{L}[\p{L}\p{M}0-9_-]*$', unicode: true);

/// Signs that draw nothing, some of which are letters and marks.
final _unseen = RegExp(r'\p{Default_Ignorable_Code_Point}', unicode: true);
