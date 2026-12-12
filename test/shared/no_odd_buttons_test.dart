import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A button that names a shape of its own is a button of another kind.
///
/// The theme gives every button one shape (`button_shape_test.dart`), and
/// three things in the source get past it: a round shape named outright,
/// a style or a theme of buttons with a shape of its own, and an [InkWell]
/// with no corners, whose ink is a sharp rectangle. A `GestureDetector` that
/// is a button is not seen here: the source does not tell it from a row.
void main() {
  /// Circles that are not buttons.
  const circles = <String, String>{
    'lib/todo/todo_pane.dart': 'the dots of a handle',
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
    'lib/tracker/tracker_stage_stats_view.dart': (3, 'underlined links'),
    'lib/window/file_tabs_bar.dart': (2, 'a tab, and a row of their list'),
    'lib/window/old_versions_strip.dart': (1, 'a strip across the side'),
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
