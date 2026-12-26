// The SF font is read from macOS's own fonts: a Linux runner has none.
@Tags(['macos'])
library;

import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/held_header.dart';
import 'package:saqlume/console/held_view.dart';
import 'package:saqlume/console/session_words.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/tracker/tracker_grid.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_pill.dart';

/// The faces the mock of task 237 measured its header in: Roboto, which the
/// framework carries, for the window's words, and a Mac's SF Mono for the
/// console's. The test font's squares are wider than any letter and would
/// wrap the line view onto lines it never takes.
final _fonts =
    '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
    'material_fonts';
final _sfMono = File('/System/Library/Fonts/SFNSMono.ttf');

Future<void> _load(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final file in files) {
    loader.addFont(
      Future.value(ByteData.sublistView(File(file).readAsBytesSync())),
    );
  }
  await loader.load();
}

const _cycle = [
  TrackerStageMark(id: 'requirements', name: 'Requirements'),
  TrackerStageMark(id: 'design', name: 'Design'),
  TrackerStageMark(id: 'plan', name: 'Plan'),
  TrackerStageMark(id: 'build', name: 'Build'),
  TrackerStageMark(id: 'review', name: 'Review'),
  TrackerStageMark(id: 'check', name: 'Check'),
];
const _epicCycle = [
  TrackerStageMark(id: 'plan', name: 'Plan'),
  TrackerStageMark(id: 'work', name: 'Work'),
  TrackerStageMark(id: 'wrap-up', name: 'Wrap-up'),
];

HeldTask _held(
  int number,
  String title, {
  HeldKind kind = HeldKind.task,
  String stage = 'build',
  int? within,
  List<TrackerStageMark>? cycle,
  bool calling = false,
}) {
  final of = cycle ?? (kind == HeldKind.task ? _cycle : _epicCycle);
  final item = TrackerItem(
    number: number,
    folder: '$number-item',
    isEpic: kind != HeldKind.task,
    epic: within,
    title: title,
    status: kind == HeldKind.task ? TrackerStatus.working : null,
    order: 0,
    created: null,
    closed: null,
    entries: 0,
    images: 0,
    headerBroken: false,
    duplicate: false,
    stage: stage,
    entered: [
      for (final mark in of.takeWhile((mark) => mark.id != stage)) mark.id,
    ],
  );
  return (
    kind: kind,
    type: kind == HeldKind.task ? TrackerTypeKey.feature : null,
    workflow: null,
    number: number,
    title: title,
    label: '#$number $title',
    state: calling ? 'waits for you' : 'in progress',
    pill: (_) => calling
        ? const TrackerPill(
            words: 'WAITS FOR YOU',
            colour: Color(0xFFFF8C1A),
            onPlate: true,
          )
        : const TrackerPill(
            words: 'IN PROGRESS',
            colour: Color(0xFF51906D),
            onPlate: true,
          ),
    lineState: (_) => const SizedBox.shrink(),
    calling: calling,
    plainWork: !calling,
    block: CompactBlockKind.trackerWorking,
    open: () {},
    turnType: null,
    routine: false,
    routineKind: RoutineKind.periodic,
    stages: (cycle: of, item: item, read: (build) => build(const {})),
    progress: kind == HeldKind.epic ? (done: 9, total: 15) : null,
    epic: kind == HeldKind.epic ? (project: '/p', number: number) : null,
    within: within == null ? null : (project: '/p', number: within),
  );
}

void main() {
  setUpAll(() async {
    final roboto = [
      '$_fonts/Roboto-Regular.ttf',
      '$_fonts/Roboto-Medium.ttf',
      '$_fonts/Roboto-Bold.ttf',
    ];
    for (final family in const [
      'Roboto',
      '.AppleSystemUIFont',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
    ]) {
      await _load(family, roboto);
    }
    await _load('MaterialIcons', ['$_fonts/MaterialIcons-Regular.otf']);
    if (_sfMono.existsSync()) {
      await _load(consoleTextStyle.fontFamily, [_sfMono.path]);
    }
  });

  // Task 237, new case 1, requirement 7 of its first round: «в виде 3 при
  // ширине 480 эпик с шестью задачами, девятью выполненными и задачей вне
  // эпика — не выше 8 строк консоли». The header of task 182 took 27.
  testWidgets('in a line, an epic of six tasks, nine closed and a task of no '
      'epic take no more than eight lines of the console at 480', (
    tester,
  ) async {
    const epic = (project: '/p', number: 207);
    final header = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeDarkTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          color: panelGround(Brightness.dark),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Roboto'),
            child: Align(
              alignment: Alignment.topLeft,
              // The centre at 480, less the field's insets of the mock.
              child: SizedBox(
                width: 472,
                child: HeldHeader(
                  key: header,
                  view: HeldView.line,
                  tasks: [
                    _held(
                      207,
                      'Conversation and Task rework',
                      kind: HeldKind.epic,
                      stage: 'work',
                    ),
                    for (final number in [237, 238, 195, 213, 209, 223])
                      _held(number, 'the task $number', within: 207),
                    _held(246, 'check the limits', stage: 'review'),
                  ],
                  closedUnder: {
                    epic: [
                      for (final number in [
                        89,
                        196,
                        160,
                        118,
                        86,
                        225,
                        208,
                        182,
                        185,
                      ])
                        (
                          project: '/p',
                          number: number,
                          done: number != 118,
                          title: 'the task $number',
                          open: () {},
                          epic: epic,
                        ),
                    ],
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final line = TrackerGrid.of(consoleTextStyle).cell.height;
    final high = tester.getSize(find.byKey(header)).height;
    expect(high, lessThanOrEqualTo(8 * line), reason: '${high / line} lines');
    for (final number in [237, 238, 195, 213, 209, 223, 246]) {
      expect(
        find.byKey(ValueKey('held-$number-line')),
        findsOneWidget,
        reason: '#$number',
      );
    }
  });

  // Task 237, finding 1 of its review: «название этапа из workflow любой
  // длины. Плашка шире строки обрезается многоточием внутри себя» (risk 3
  // of its design). On an epic's band, which carries its pill, progress
  // and the button too, the stage now ran out of it by 35 points.
  for (final view in [HeldView.compact, HeldView.line]) {
    testWidgets('on the band of an epic waiting for the owner, a stage '
        'named longer than it holds is cut with an ellipsis at 472 '
        '(${view.name})', (tester) async {
      const name = 'Acceptance of the whole release by the owner';
      expect(name.length, 44);
      await tester.pumpWidget(
        MaterialApp(
          theme: saqlumeDarkTheme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            color: panelGround(Brightness.dark),
            child: DefaultTextStyle(
              style: const TextStyle(fontFamily: 'Roboto'),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 472,
                  child: HeldHeader(
                    view: view,
                    tasks: [
                      _held(
                        207,
                        'Conversation and Task rework',
                        kind: HeldKind.epic,
                        stage: 'work',
                        calling: true,
                        cycle: const [
                          TrackerStageMark(id: 'plan', name: 'Plan'),
                          TrackerStageMark(id: 'work', name: name),
                          TrackerStageMark(id: 'wrap-up', name: 'Wrap-up'),
                        ],
                      ),
                      _held(80, 'the header', within: 207),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final now = find.byKey(const ValueKey('held-207-now'));
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(of: now, matching: find.byType(RichText)),
      );
      expect(words.text.toPlainText(), name);
      expect(words.didExceedMaxLines, isTrue, reason: 'cut with an ellipsis');
      final band = tester.getRect(find.byKey(const ValueKey('held-207-band')));
      final stage = tester.getRect(now);
      expect(stage.right, lessThanOrEqualTo(band.right));
      // The title, the pill and the button keep their room.
      for (final key in ['held-207', 'held-207-state', 'held-view-button']) {
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        expect(rect.width, greaterThan(0), reason: key);
        expect(rect.right, lessThanOrEqualTo(band.right), reason: key);
      }
    });
  }

  // Task 245: an epic's band over the Conversation wears its peak before
  // its number, in the band's words; a task's plate has none.
  testWidgets("an epic's band wears its peak, a task's plate none", (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeDarkTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 472,
              child: HeldHeader(
                view: HeldView.full,
                tasks: [
                  _held(207, 'Rework', kind: HeldKind.epic, stage: 'work'),
                  _held(80, 'the header', within: 207),
                  _held(90, 'a task of its own'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final sign = find.byKey(const ValueKey('held-207-epic-sign'));
    expect(tester.widget<AgentMark>(sign).sign, AgentSign.peak);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('held-207-band')),
        matching: sign,
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('held-80-epic-sign')), findsNothing);
    expect(find.byKey(const ValueKey('held-90-epic-sign')), findsNothing);
  });
}
