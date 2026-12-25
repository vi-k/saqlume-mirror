import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/tracker/tracker_directory.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_numbers.dart';

/// Which tasks words name, of this project or another (task 527): the window
/// and the helper read one rule, held to one list of cases. The helper's side
/// is `TrackerMentionsTests.swift`.
void main() {
  final fixture = jsonDecode(
    File('protocol/fixtures/tracker-mentions.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final own = fixture['own']! as Map<String, Object?>;
  final project = own['project']! as String;
  final known = TrackerKnownNumbers(
    TrackerList.fromJson({
      'project': project,
      'items': [
        for (final range in (own['numbers']! as List).cast<List<Object?>>())
          for (var n = range[0]! as int; n <= (range[1]! as int); n++)
            {'number': n, 'folder': '$n', 'title': 'T', 'status': 'open'},
      ],
      'routine_archive': [
        for (final key in own['routines']! as List<Object?>)
          {'key': key, 'title': 'R'},
      ],
    }),
    null,
    TrackerDirectory.fromJson({
      'mark': 1,
      'projects': [own, ...fixture['others']! as List<Object?>],
    }),
  );

  final cases = (fixture['cases']! as List).cast<Map<String, Object?>>();
  for (final one in cases) {
    test('${one['why']}: ${jsonEncode(one['text'])}', () {
      final doc = MdDoc.parse(one['text']! as String, numbers: known.links);
      final said = [
        for (var node = 0; node < doc.nodes.length; node++)
          for (final run in mdRuns(doc, node))
            if (run.target case final target?)
              if (trackerItemOfAddress(target)
                  case (:final item, project: final other)?)
                {
                  // A paragraph's line end is a space to the page.
                  'said': run.text.replaceAll('\n', ' '),
                  'project': other ?? project,
                  ...switch (item) {
                    TrackerNumber(:final value) => {'number': value},
                    TrackerRoutineKey(:final value) => {'routine': value},
                  },
                },
      ];
      expect(said, one['mentions']);
    });
  }

  test(
    'the list of cases is read',
    () => expect(cases.length, greaterThan(30)),
  );

  // A text of other words around the links is the words as written.
  test('a name before a number leaves the words as they are', () {
    const text = 'см. tez #41, **tez#40** и sq #527';
    final doc = MdDoc.parse(text, numbers: known.links);
    expect(
      mdRuns(doc, 0).map((run) => run.text).join(),
      'см. tez #41, tez#40 и sq #527',
    );
  });
}
