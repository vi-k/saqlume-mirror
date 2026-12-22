import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/action_log.dart';

/// What the window writes into the journal of the owner's actions from now
/// to the end of the case, a line each.
///
/// The case fails at its end for a line that held anything an action may not
/// say of itself ([wordsIn]): whatever it pressed, no text of the owner's
/// gets into the journal unseen.
List<Map<String, Object?>> actionsHeard() {
  final heard = <Map<String, Object?>>[];
  final loose = <String>[];
  actionLog.writeTo((line) {
    heard.add(jsonDecode(line) as Map<String, Object?>);
    if (wordsIn(line).isNotEmpty) loose.add(line);
  });
  addTearDown(() {
    actionLog.writeTo(null);
    expect(loose, isEmpty, reason: "words of the owner's in the journal");
  });
  return heard;
}

/// The fields of [line] that are none of [sentActionFields] or hold more
/// than an id, a number, a yes or no or a word of the app's own; none for the
/// press on a suggestion, the one line with the owner's words in it.
List<String> wordsIn(String line) {
  final said = jsonDecode(line) as Map<String, Object?>;
  if (said['event'] == 'suggestion_pressed') return const [];
  final clean = actionLine(line) ?? const {};
  return [
    for (final MapEntry(:key, :value) in said.entries)
      // A type of a project's own leaves the Mac as `custom`, not as its
      // key: a word of the owner's kept back, not one let through.
      if (clean[key] != value && !(key == 'to' && clean[key] == sentCustomType))
        key,
  ];
}
