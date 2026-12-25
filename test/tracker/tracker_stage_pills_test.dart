import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_palette.dart' show panelGround;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agents_block.dart' show markCalling;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart' show tintedGround;
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_stage_pills.dart';
import 'package:saqlume/tracker/tracker_stage_strip.dart';

import '../support/contrast.dart';

const _cycle = [
  TrackerStageMark(id: 'requirements', name: 'Requirements'),
  TrackerStageMark(id: 'design', name: 'Design'),
  TrackerStageMark(id: 'plan', name: 'Plan'),
  TrackerStageMark(id: 'build', name: 'Build'),
  TrackerStageMark(id: 'review', name: 'Review'),
  TrackerStageMark(id: 'check', name: 'Check'),
];

/// A task at [stage], having entered [entered] and skipped [skipped].
TrackerItem _task({
  String stage = 'build',
  List<String> entered = const ['requirements', 'design'],
  List<String> skipped = const ['plan'],
  TrackerStatus status = TrackerStatus.working,
}) => TrackerItem(
  number: 237,
  folder: '237-header',
  isEpic: false,
  epic: null,
  title: 'the header',
  status: status,
  order: 0,
  created: null,
  closed: null,
  entries: 0,
  images: 0,
  headerBroken: false,
  duplicate: false,
  stage: stage,
  entered: entered,
  skipped: skipped,
);

const _yellow = SectionPaint(hue: SectionHue.yellow, step: 0, byOwner: true);

void main() {
  // Task 508: no work goes on a deferred task, so the stage it reached is
  // quiet, as a dropped one's; back in the plan, it is the stage now again.
  test('a deferred task stands at no stage till it is back in the plan', () {
    const before = [
      TrackerStageState.passed,
      TrackerStageState.passed,
      TrackerStageState.skipped,
    ];
    const after = [TrackerStageState.ahead, TrackerStageState.ahead];
    for (final status in [TrackerStatus.deferred, TrackerStatus.dropped]) {
      final item = _task(status: status);
      expect(trackerStageStates(_cycle, item), [
        ...before,
        TrackerStageState.ahead,
        ...after,
      ]);
      expect(trackerStageNow(_cycle, item), isNull);
    }
    final back = _task(status: TrackerStatus.open);
    expect(trackerStageStates(_cycle, back), [
      ...before,
      TrackerStageState.current,
      ...after,
    ]);
    expect(trackerStageNow(_cycle, back)!.id, 'build');
  });

  // «черный цвет для непройденных этапов - плохо. давай контур» (the
  // owner, 2026-12-09 20:50), then «#237 А1, принимаю» (21:46): a stage
  // ahead is a contour a step from its block's colour, a stage passed is
  // its colour at 30 % with a green tick, the stage now solid in its
  // block's words — or calling, for an item waiting for the owner.
  for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
    final brightness = theme.brightness;
    test('the colours of the stages on a plate, in the ${brightness.name} '
        'theme', () {
      final colour = _yellow.colour(brightness);
      final plate = tintedGround(theme, colour, depth: 2);
      final inks = trackerStageInks(theme, _yellow, plate);
      final step = const SectionPaint(
        hue: SectionHue.yellow,
        step: 1,
        byOwner: true,
      ).colour(brightness);
      expect(inks.ahead, step);
      expect(inks.ahead, isNot(colour));
      expect(
        inks.passed,
        Color.alphaBlend(colour.withValues(alpha: 0.3), plate),
      );
      expect(inks.tick, sectionHueColour(SectionHue.green, brightness));
      expect(inks.cross, sectionHueColour(SectionHue.red, brightness));
      expect(inks.fillNow(calling: false), _yellow.words(brightness));
      expect(inks.fillNow(calling: true), markCalling(brightness));
      expect(
        inks.inkNow(calling: false),
        anyOf(theme.colorScheme.onSurface, panelGround(brightness)),
      );
    });

    // A2, the block's colour itself, sank to 2.75 on the grey in the dark
    // theme; A1 keeps the contour over 3:1 in every colour.
    test('a stage ahead stands out of a plate of an epic in every colour of '
        'the palette, in the ${brightness.name} theme', () {
      for (final hue in SectionHue.values) {
        for (final byOwner in [false, true]) {
          final paint = SectionPaint(hue: hue, step: 0, byOwner: byOwner);
          final plate = tintedGround(theme, paint.colour(brightness), depth: 2);
          final inks = trackerStageInks(theme, paint, plate);
          expect(
            contrast(inks.ahead, plate),
            greaterThanOrEqualTo(3.0),
            reason: hue.name,
          );
        }
      }
    });

    testWidgets('the pills of the stages are drawn in those colours, in the '
        '${brightness.name} theme', (tester) async {
      final colour = _yellow.colour(brightness);
      final plate = tintedGround(theme, colour, depth: 2);
      final inks = trackerStageInks(theme, _yellow, plate);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 800,
              child: TrackerStagePills(
                cycle: _cycle,
                item: _task(),
                paint: _yellow,
                plate: plate,
                keyPrefix: 'p',
              ),
            ),
          ),
        ),
      );
      BoxDecoration box(String id) =>
          tester
                  .widget<Container>(
                    find
                        .descendant(
                          of: find.byKey(ValueKey('p-$id')),
                          matching: find.byType(Container),
                          matchRoot: true,
                        )
                        .first,
                  )
                  .decoration!
              as BoxDecoration;
      Color? words(String id, String name) => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(ValueKey('p-$id')),
              matching: find.text(name),
            ),
          )
          .style
          ?.color;

      // Passed, with the green tick.
      expect(box('design').color, inks.passed);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('p-design-tick')))
            .style
            ?.color,
        inks.tick,
      );
      // Skipped, with the red cross, struck out.
      expect(box('plan').color, inks.passed);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('p-plan-cross')))
            .style
            ?.color,
        inks.cross,
      );
      // The stage now, solid in the block's words.
      expect(box('build').color, _yellow.words(brightness));
      // Ahead: no fill, the frame and the words one colour, a step on.
      for (final (id, name) in [('review', 'Review'), ('check', 'Check')]) {
        expect(box(id).color, isNull, reason: id);
        expect((box(id).border! as Border).top.color, inks.ahead, reason: id);
        expect(words(id, name), inks.ahead, reason: id);
      }
    });

    // Task 237, the sixth mock: «· круг 1 из 3 · 40 мин из 4 ч» in the
    // stage now at 72 % of its name's ink, not vying with the name.
    testWidgets('the counts in the stage now wear 72 % of its ink, in the '
        '${brightness.name} theme', (tester) async {
      const cycle = [
        TrackerStageMark(id: 'requirements', name: 'Requirements'),
        TrackerStageMark(
          id: 'review',
          name: 'Review',
          rounds: 3,
          limit: Duration(hours: 4),
        ),
      ];
      final plate = tintedGround(theme, _yellow.colour(brightness), depth: 2);
      final inks = trackerStageInks(theme, _yellow, plate);
      final item = TrackerItem(
        number: 223,
        folder: '223-prompt',
        isEpic: false,
        epic: null,
        title: 'the prompt',
        status: TrackerStatus.working,
        order: 0,
        created: null,
        closed: null,
        entries: 0,
        images: 0,
        headerBroken: false,
        duplicate: false,
        stage: 'review',
        entered: const ['requirements'],
        limits: const TrackerItemLimits(
          stage: 'review',
          round: 1,
          worked: Duration(minutes: 40),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Align(
            alignment: Alignment.topLeft,
            child: TrackerStagePills(
              cycle: cycle,
              item: item,
              paint: _yellow,
              plate: plate,
              keyPrefix: 'p',
            ),
          ),
        ),
      );
      final spans = <TextSpan>[];
      tester
          .widget<RichText>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('p-review')),
                  matching: find.byType(RichText),
                )
                .first,
          )
          .text
          .visitChildren((span) {
            if (span is TextSpan && span.text != null) spans.add(span);
            return true;
          });
      expect(spans.map((span) => span.text), ['Review', startsWith(' · ')]);
      final ink = inks.inkNow(calling: false);
      expect(spans.first.style!.color, ink);
      expect(spans.last.style!.color, ink.withValues(alpha: 0.72));
    });
  }
}
