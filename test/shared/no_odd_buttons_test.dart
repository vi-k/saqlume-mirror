import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A button that names a shape of its own is a button of another kind.
///
/// The theme gives every button one shape (`button_shape_test.dart`), and
/// three things in the source get past it: a round shape named outright,
/// a style or a theme of buttons with a shape of its own, and an [InkWell]
/// with no corners, whose ink is a sharp rectangle. A fourth is a press
/// made by hand, a `GestureDetector` beside a `MouseRegion` with the hand:
/// a button of that kind is `PlainPress` (`lib/shared/app_buttons.dart`).
/// Only the two put straight into each other are seen, the detector the
/// region's child or the region the detector's (through a `Builder` too):
/// a `Padding` or a `Listener` between them hides the press from it.
void main() {
  /// Circles that are not buttons.
  const circles = <String, String>{
    'lib/todo/todo_pane.dart': 'the dots of a handle',
    'lib/tracker/tracker_epic_tasks.dart':
        'the dot of a tab whose epic waits for the owner',
  };

  /// Who sets the buttons' theme; `button_shape_test.dart` looks at each.
  const themes = <String>{
    'lib/app/localized_app.dart',
    'lib/app/app_dialog.dart',
    'lib/dashboard/dashboard_theme.dart',
  };

  /// What is pressed, has no corners and is no button: how many there are in
  /// a file, and what they are.
  const sharp = <String, (int, String)>{
    'lib/console/history_list.dart': (1, 'a row of the list'),
    'lib/panel/blocks/agents_block.dart': (1, 'an item of a menu'),
    'lib/panel/compact_block.dart': (
      2,
      'the headings of a block and of a section, clipped by their band',
    ),
    'lib/todo/todo_row_parts.dart': (1, 'the row that folds the done tasks'),
    'lib/window/file_tabs_bar.dart': (2, 'a tab, and a row of their list'),
    'lib/window/old_versions_strip.dart': (1, 'a strip across the side'),
  };

  /// What is pressed under the hand and made by hand, not a `PlainPress`:
  /// how many there are in a file, and why each is not one.
  const byHand = <String, (int, String)>{
    'lib/console/console_tabs.dart': (1, 'a tab of the console'),
    'lib/console/conversation_offers.dart': (1, 'the line that folds offers'),
    'lib/console/conversation_view.dart': (
      1,
      'the raised plate to the end, which takes the press by its ground',
    ),
    'lib/console/drawer_line.dart': (
      1,
      "a button of the handle, lit in the handle's colour",
    ),
    'lib/console/held_view_button.dart': (
      1,
      'the sign of the views, with the hand while it is dead too',
    ),
    'lib/console/picker_card.dart': (1, 'a row of the picker'),
    'lib/console/session_words.dart': (
      2,
      'the count of answers, a link; a suggestion, lit by its own ground',
    ),
    'lib/panel/blocks/git_block.dart': (1, 'a link to a pull request'),
    'lib/panel/compact_block.dart': (
      2,
      'the line of an empty block, under its heading and under its band',
    ),
    'lib/panel/hover_card.dart': (2, 'a link and a command typed'),
    'lib/shared/entry_pictures.dart': (
      1,
      'a picture of an entry, a link to its file',
    ),
    'lib/shared/waiting_pictures.dart': (1, 'a link to shrink a picture'),
    'lib/tracker/tracker_bar.dart': (1, 'a word of the bar, lit by itself'),
    'lib/tracker/tracker_card.dart': (1, 'a link to a task waited on'),
    'lib/tracker/tracker_feed.dart': (1, 'a word to press, lit by itself'),
    'lib/tracker/tracker_new_view.dart': (
      1,
      'the pill of a new task, which takes the press by its ground',
    ),
    'lib/tracker/tracker_row_parts.dart': (1, 'a tag, a link'),
    'lib/tracker/tracker_rows.dart': (1, 'the row that folds a group'),
    'lib/tracker/tracker_task_view.dart': (
      4,
      "links to files and to a release's task",
    ),
    'lib/window/consent_plaque.dart': (1, 'the plaque, lit by itself'),
  };

  final sources = {
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File &&
          file.path.endsWith('.dart') &&
          !file.path.startsWith('lib/l10n/'))
        file.path: file
            .readAsLinesSync()
            .where((line) => !line.trimLeft().startsWith('//'))
            .join('\n'),
  };

  test('no button names a round shape', () {
    final round = RegExp(r'\b(StadiumBorder|CircleBorder)\b');
    final offenders = [
      for (final MapEntry(key: path, value: source) in sources.entries)
        if (round.hasMatch(source) ||
            source.contains('BoxShape.circle') && !circles.containsKey(path))
          path,
    ];
    expect(offenders, isEmpty);
  });

  test("no button has a shape besides the app's", () {
    final style = RegExp(
      r'\b(?:(?:Icon|Text|Filled|Outlined|Elevated)Button\.styleFrom'
      r'|ButtonStyle)\(',
    );
    final theme = RegExp(
      r'\b(?:Icon|Text|Filled|Outlined|Elevated|Segmented)ButtonThemeData\(',
    );
    final offenders = [
      for (final MapEntry(key: path, value: source) in sources.entries)
        if (path != 'lib/shared/button_shape.dart') ...[
          for (final call in style.allMatches(source))
            if (_named(source, call.end)['shape'] case final shape?
                when !shape.contains('buttonShape'))
              '$path: $shape',
          if (!themes.contains(path) && theme.hasMatch(source))
            '$path: a theme of buttons',
        ],
    ];
    expect(offenders, isEmpty);
  });

  test('no button has sharp corners', () {
    final ink = RegExp(r'\bInk(?:Well|Response)\(');
    final found = <String, int>{};
    for (final MapEntry(key: path, value: source) in sources.entries) {
      for (final call in ink.allMatches(source)) {
        final named = _named(source, call.end);
        if (named.containsKey('borderRadius') ||
            named.containsKey('customBorder')) {
          continue;
        }
        found[path] = (found[path] ?? 0) + 1;
      }
    }
    // Both ways: an exception nobody needs any more lets the next one in.
    expect(found, {
      for (final MapEntry(key: path, value: (count, _)) in sharp.entries)
        path: count,
    });
  });

  /// A sign that takes a press with the hand over it, as a fold's chevron,
  /// was a `GestureDetector` and a `MouseRegion` put together anew in each
  /// place, and nothing said it was a button (task 271).
  test('no button is a press made by hand', () {
    final region = RegExp(r'\bMouseRegion\(');
    final detector = RegExp(r'\bGestureDetector\(');
    final throughBuilder = RegExp(
      r'^(?:Builder\(\s*builder:\s*\(\w*\)\s*=>\s*)?MouseRegion\(',
    );
    bool hand(Map<String, String> named) =>
        named['cursor']?.contains('SystemMouseCursors.click') ?? false;
    final found = <String, int>{};
    for (final MapEntry(key: path, value: source) in sources.entries) {
      if (path == 'lib/shared/app_buttons.dart') continue;
      var count = 0;
      // The hand around the press, or the press around the hand.
      for (final call in region.allMatches(source)) {
        final named = _named(source, call.end);
        if (hand(named) &&
            (named['child']?.startsWith('GestureDetector(') ?? false)) {
          count++;
        }
      }
      for (final call in detector.allMatches(source)) {
        final child = _named(source, call.end)['child'];
        if (child == null || throughBuilder.matchAsPrefix(child) == null) {
          continue;
        }
        final inner = source.indexOf('MouseRegion(', call.end);
        if (hand(_named(source, inner + 'MouseRegion('.length))) count++;
      }
      if (count > 0) found[path] = count;
    }
    expect(found, {
      for (final MapEntry(key: path, value: (count, _)) in byHand.entries)
        path: count,
    });
  });
}

/// The named arguments of the call whose bracket opens right before [start],
/// each with its source; those of the calls within it are not its own.
Map<String, String> _named(String source, int start) {
  final arguments = <String>[];
  var depth = 1;
  var from = start;
  for (var at = start; at < source.length && depth > 0; at++) {
    switch (source[at]) {
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        depth--;
        if (depth == 0) arguments.add(source.substring(from, at));
      case ',' when depth == 1:
        arguments.add(source.substring(from, at));
        from = at + 1;
    }
  }
  final name = RegExp(r'^\s*(\w+):');
  return {
    for (final argument in arguments)
      if (name.firstMatch(argument) case final match?)
        match[1]!: argument.substring(match.end).trim(),
  };
}
