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
import 'package:saqlume/console/held_plates.dart';
import 'package:saqlume/console/session_words.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/panel/blocks/section_colours.dart'
    show defaultSectionPaint;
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
  List<TrackerStageMark>? cycle,
  bool calling = false,
}) {
  final of = cycle ?? (kind == HeldKind.task ? _cycle : _epicCycle);
  final item = TrackerItem(
    number: number,
    folder: '$number-item',
    isEpic: kind != HeldKind.task,
    epic: null,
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
    ref: '#$number',
    fields: null,
    title: title,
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
    onAddress: (_) {},
    routine: false,
    routineKind: RoutineKind.periodic,
    stages: (cycle: of, item: item, read: (build) => build(const {})),
    progress: kind == HeldKind.epic ? (done: 9, total: 15) : null,
  );
}

/// [epic] with [tasks] under its band.
Widget _section(HeldView view, HeldTask epic, List<HeldTask> tasks) =>
    HeldItemSection(
      (task: epic, stages: GlobalKey()),
      paint: defaultSectionPaint,
      view: view,
      rows: [
        for (final task in tasks)
          HeldTaskPlate(
            (task: task, stages: GlobalKey()),
            view: view,
            epic: defaultSectionPaint,
          ),
      ],
    );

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

  // Task 237, finding 1 of its review: «название этапа из workflow любой
  // длины. Плашка шире строки обрезается многоточием внутри себя» (risk 3
  // of its design). On an epic's band, which carries its pill, progress
  // and, then, the button too, the stage now ran out of it by 35 points.
  {
    testWidgets('on the band of an epic waiting for the owner, a stage '
        'named longer than it holds is cut with an ellipsis at 472', (
      tester,
    ) async {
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
                  child: _section(
                    HeldView.compact,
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
                    [_held(80, 'the header')],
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
      // The title and the pill keep their room.
      for (final key in ['held-207', 'held-207-state']) {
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
              child: _section(
                HeldView.full,
                _held(207, 'Rework', kind: HeldKind.epic, stage: 'work'),
                [_held(80, 'the header')],
              ),
            ),
          ),
        ),
      ),
    );
    final sign = find.byKey(const ValueKey('held-207-band-sign'));
    expect(tester.widget<AgentMark>(sign).sign, AgentSign.peak);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('held-207-band')),
        matching: sign,
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('held-80-band-sign')), findsNothing);
  });
}
