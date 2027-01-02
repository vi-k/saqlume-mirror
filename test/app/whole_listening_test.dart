import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A widget that listens to the whole controller is built again at every
/// word of the helper, several times a second while sessions work, whatever
/// it shows; one that listens to the whole book of the trackers, at every
/// word of any project's. The panel, the centre and the tab «In Progress»
/// each stuttered of it (#615). What shows a value selects it
/// (`AppSelector`, `lib/app/app_scope.dart`; `TrackerSelector`,
/// `lib/tracker/tracker_scope.dart`), or listens through a
/// `ListenableSelector`, which is built again only as its choice changes.
///
/// Only what is written straight is seen: `listenable:` and
/// `Listenable.merge([…])` with the controller or the book named in them. A
/// listener under another name, or put by `addListener`, passes; the cases
/// that count what is built (`test/panel/panel_rebuilds_test.dart`) see it.
void main() {
  /// Who listens to one of the two whole: how many times in a file, and why.
  const whole = <String, (int, String)>{
    'lib/main.dart': (1, 'the poller of the limits, which builds nothing'),
    'lib/panel/blocks/changes_block.dart': (1, 'a block of one project'),
    'lib/panel/blocks/open_files_block.dart': (1, 'a block of one project'),
    'lib/panel/blocks/tracker_backlog_block.dart': (1, 'a block of a tracker'),
    'lib/panel/blocks/tracker_releases_block.dart': (1, 'a block of a tracker'),
    'lib/panel/blocks/tracker_routine_block.dart': (2, 'a block of a tracker'),
    'lib/panel/blocks/tracker_shelf_block.dart': (2, 'a block of a tracker'),
    'lib/panel/blocks/tracker_working_block.dart': (1, 'a block of a tracker'),
    'lib/panel/compact_panel.dart': (
      4,
      "an open card's buttons and a section's card, which know alone what "
          'they read; the checkout followed, which builds nothing; the '
          "sessions' block and a session's card, which count the decisions "
          'on the items of any project',
    ),
    'lib/panel/session_presses.dart': (1, 'a question while it is open'),
    'lib/shared/dialogs/device_shutdown_dialog.dart': (
      1,
      'a dialog while it is open',
    ),
    'lib/tracker/tracker_rows.dart': (1, 'the rows of a tracker'),
    'lib/tracker/tracker_start_offer.dart': (1, 'the offer of a tracker'),
    'lib/window/saqlume_window.dart': (
      7,
      'the counts of the rail, which select under it; the colours of the '
          'blocks, whose child is kept; the refused import; the list of the '
          "changes; the words «empty now» of a panel's menu while it is open",
    ),
    'lib/window/session_end_place.dart': (1, 'a question while it is open'),
    'lib/window/status_bar.dart': (1, 'one row of words'),
    'lib/window/window_settings_sync.dart': (
      1,
      'the settings kept, which builds nothing',
    ),
  };

  test('nobody new listens to the whole controller or the whole book', () {
    final found = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          if (_wholeIn(file) case final count when count > 0) file.path: count,
    };
    final wrong = [
      for (final path in {...found.keys, ...whole.keys}.toList()..sort())
        if ((found[path] ?? 0, whole[path]?.$1 ?? 0)
            case (final now, final known) when now != known)
          '$path: $now, known $known',
    ];
    expect(
      wrong,
      isEmpty,
      reason:
          'Select what the widget shows with AppSelector instead of '
          'listening to all of it («Подписка на известия» in '
          'docs/conventions.md). What has to listen whole, or listens no '
          'more, goes to the list above with its count and the reason.',
    );
  });

  test('a listener to the whole is seen however it is written', () {
    int count(String source) => _wholeOf(source, inTracker: false);
    expect(count('ListenableBuilder(listenable: widget.controller, b: 1)'), 1);
    expect(count('ListenableBuilder(listenable: tracker)'), 1);
    expect(count('Listenable.merge([a(b, c), ?widget.tracker, _tracker])'), 2);
    expect(count('Listenable.merge([\n  controller,\n  shown,\n])'), 1);
    expect(count('Listenable.merge([if (a) controller.runs, shown])'), 0);
    expect(count('f(controller, listenable: shown)'), 0);
    expect(count('ListenableSelector(\n listenable: controller,)'), 0);
    expect(
      count('ListenableSelector(listenable: Listenable.merge([tracker]))'),
      0,
    );
    expect(
      count('ListenableSelector(a: 1), ListenableBuilder(listenable: tracker)'),
      1,
    );
  });
}

/// What stands before the `listenable:` of a `ListenableSelector`, its own
/// `Listenable.merge` too.
final _selects = RegExp(
  r'\bListenableSelector(?:<[^()]*>)?\(\s*(?:key: [^,]*,\s*)?'
  r'(?:listenable:\s*)?$',
);

int _wholeIn(File file) => _wholeOf(
  file
      .readAsLinesSync()
      .where((line) => !line.trimLeft().startsWith('//'))
      .join('\n'),
  inTracker: file.path.startsWith('lib/tracker/'),
);

/// How many times [source] listens to one of the two whole. The trackers' own
/// files, [inTracker], call their book `book`; elsewhere that is another one.
int _wholeOf(String source, {required bool inTracker}) {
  final whole = RegExp(
    r'^\??(?:widget\.)?_?(?:controller|sessionsController|tracker'
    '${inTracker ? '|book' : ''})\$',
  );
  return RegExp(r'\blistenable:|\bListenable\.merge\(\[')
      .allMatches(source)
      .where((call) => !_selects.hasMatch(source.substring(0, call.start)))
      .expand(
        (call) =>
            _parts(source, call.end, one: call[0]!.startsWith('listenable')),
      )
      .where(whole.hasMatch)
      .length;
}

/// The expressions of a list from [start] to its end, or [one] argument.
Iterable<String> _parts(String source, int start, {required bool one}) sync* {
  var depth = 0;
  var from = start;
  for (var at = start; at < source.length; at++) {
    final char = source[at];
    if ('([{'.contains(char)) depth++;
    final closes = ')]}'.contains(char) && depth-- == 0;
    if (closes || char == ',' && depth == 0) {
      yield source.substring(from, at).trim();
      if (one || closes) return;
      from = at + 1;
    }
  }
}
