// Task 265: what is quiet inside a tracker's coloured plate leans to the
// plate's colour by one fraction, [trackerQuietLean] — 0.1 first, «сделай
// 0.1. на пробе надо будет ещё раз посмотреть» (the owner, 2026-12-11 21:42),
// 0.2 since «хочу теперь изменить и поставить 0.2» (2026-12-13) — each from
// its own grey; off a plate nothing changes, and the colours of meaning keep
// theirs. Where the whole of it is drawn: `tracker_plate_tint_test.dart`.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show timeColour;
import 'package:saqlume/panel/blocks/agents_block.dart'
    show markCalling, markMoving;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart'
    show loudIn, panelRule, quieted, tintedGround, tintedOutline;
import 'package:saqlume/tracker/tracker_bar.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerBarDone, trackerCardTheme, trackerQuiet, trackerQuietLean;
import 'package:saqlume/tracker/tracker_stage_pills.dart';

import '../support/contrast.dart';

ThemeData _theme(Brightness b) =>
    b == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme;

/// Every hue a block may take, at the top of a block and a section inside
/// it: its colour and the ground of a plate in it.
Iterable<({String name, Color tint, Color ground})> _plates(
  ThemeData theme,
) sync* {
  for (final hue in SectionHue.values) {
    for (final depth in [0, 1]) {
      final tint = SectionPaint(
        hue: hue,
        step: depth,
        byOwner: true,
      ).colour(theme.brightness);
      yield (
        name: '${hue.name} at depth $depth',
        tint: tint,
        ground: tintedGround(theme, tint, depth: depth),
      );
    }
  }
}

const _grey = [
  TrackerStatus.open,
  TrackerStatus.deferred,
  TrackerStatus.waiting,
  TrackerStatus.dropped,
];

void main() {
  test('one fraction for the tracker, the owner\'s', () {
    expect(trackerQuietLean, 0.2);
  });

  for (final b in Brightness.values) {
    group('the formula, ${b.name}', () {
      final theme = _theme(b);
      final osv = theme.colorScheme.onSurfaceVariant;
      final quiet = quieted(theme, theme.textTheme.bodySmall)!.color!;

      test('a quiet colour leans to the plate from its own grey', () {
        for (final (:name, :tint, ground: _) in _plates(theme)) {
          expect(
            trackerQuiet(theme, tint),
            Color.lerp(quiet, tint, trackerQuietLean),
            reason: name,
          );
          expect(
            trackerQuiet(theme, tint, from: osv),
            Color.lerp(osv, tint, trackerQuietLean),
            reason: name,
          );
          expect(trackerQuietState(theme, tint), isNot(osv), reason: name);
        }
      });

      test('a grey state leans to its plate, from onSurfaceVariant', () {
        for (final (:name, :tint, ground: _) in _plates(theme)) {
          final state = trackerQuiet(theme, tint, from: osv);
          expect(trackerQuietState(theme, tint), state, reason: name);
          for (final status in _grey) {
            expect(
              trackerStatusColour(theme, status, tint: tint),
              state,
              reason: '$name, $status',
            );
          }
          expect(
            trackerEpicColour(theme, TrackerEpicState.open, tint: tint),
            state,
            reason: name,
          );
        }
      });

      test('off a plate a grey state keeps the theme\'s grey', () {
        expect(trackerQuietState(theme, null), osv);
        for (final status in _grey) {
          expect(trackerStatusColour(theme, status), osv, reason: '$status');
        }
        expect(trackerEpicColour(theme, TrackerEpicState.open), osv);
      });

      test('the colours of meaning do not lean', () {
        final tint = SectionPaint(
          hue: SectionHue.violet,
          step: 0,
          byOwner: true,
        ).colour(b);
        for (final (status, colour) in [
          (TrackerStatus.working, markMoving(b)),
          (TrackerStatus.done, markMoving(b)),
          (TrackerStatus.review, markCalling(b)),
          (TrackerStatus.returned, theme.colorScheme.error),
        ]) {
          expect(
            trackerStatusColour(theme, status, tint: tint),
            colour,
            reason: '$status',
          );
        }
        for (final state in [
          TrackerEpicState.working,
          TrackerEpicState.closed,
        ]) {
          expect(
            trackerEpicColour(theme, state, tint: tint),
            markMoving(b),
            reason: '$state',
          );
        }
      });

      test('a card on a plate is drawn in the plate\'s theme', () {
        expect(trackerCardTheme(theme, null), same(theme));
        for (final (:name, :tint, ground: _) in _plates(theme)) {
          final card = trackerCardTheme(theme, tint);
          expect(
            card.colorScheme.onSurfaceVariant,
            trackerQuiet(theme, tint),
            reason: name,
          );
          expect(card.colorScheme.outline, tintedOutline(tint), reason: name);
          expect(
            card.colorScheme.outlineVariant,
            tintedOutline(tint),
            reason: name,
          );
          // The line between a card's buttons and its facts, and the ground
          // of an epic card's bar, are the plate's.
          expect(panelRule(card), tintedOutline(tint), reason: name);
        }
      });

      // Task 273: the part done of an epic's bar on its track, on every
      // plate.
      test('an epic\'s bar is seen on every plate', () {
        for (final (:name, :tint, :ground) in _plates(theme)) {
          expect(
            contrast(
              trackerBarDone(theme, tint),
              Color.alphaBlend(tintedOutline(tint), ground),
            ),
            greaterThanOrEqualTo(3.0),
            reason: name,
          );
        }
      });

      // The ▶ of a session whose console the window cannot show: the theme's
      // own disabled colour was all but the quiet ▶ on the light plates.
      test('a grey ▶ is told from a quiet one, and seen', () {
        for (final (:name, :tint, :ground) in _plates(theme)) {
          final off = Color.alphaBlend(
            trackerCardTheme(theme, tint).disabledColor,
            ground,
          );
          expect(
            contrast(off, trackerQuiet(theme, tint)),
            greaterThanOrEqualTo(1.4),
            reason: name,
          );
          expect(
            contrast(off, ground),
            greaterThanOrEqualTo(1.6),
            reason: name,
          );
        }
      });

      test('the stages and the bar of a tab take the plate\'s colours', () {
        for (final hue in SectionHue.values) {
          final paint = SectionPaint(hue: hue, step: 0, byOwner: true);
          final tint = paint.colour(b);
          final inks = trackerStageInks(
            theme,
            paint,
            tintedGround(theme, tint),
          );
          expect(
            inks.words,
            loudIn(theme, theme.textTheme.bodySmall, tint)!.color,
            reason: hue.name,
          );
          expect(
            inks.quiet,
            trackerQuiet(
              theme,
              tint,
              from: timeColour(b, theme.colorScheme.onSurface),
            ),
            reason: hue.name,
          );
          for (final depth in [0, 1]) {
            final look = TrackerBarLook.of(theme, paint, depth: depth);
            expect(look.quiet, trackerQuiet(theme, tint), reason: hue.name);
            // A field lies a step in from the plate's ground.
            expect(
              look.field,
              tintedGround(theme, tint, depth: depth + 1),
              reason: '${hue.name} at depth $depth',
            );
          }
        }
      });

      // §5.2 of the design of task 265: the words of a grey state on its
      // solid pill read as text (4.5), the colour of an outlined one stands
      // from the plate's ground as a sign does (3.0).
      test('a grey state reads on every plate', () {
        for (final (:name, :tint, :ground) in _plates(theme)) {
          final state = trackerQuietState(theme, tint);
          expect(
            contrast(trackerPillInk(theme, state), state),
            greaterThanOrEqualTo(4.5),
            reason: '$name: the words on a solid pill',
          );
          expect(
            contrast(state, ground),
            greaterThanOrEqualTo(3.0),
            reason: '$name: an outlined pill on the ground',
          );
        }
      });
    });
  }
}
