import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/compact_block.dart';

/// The ladder the mark column is drawn on, held to.
///
/// The column answers one question — whose move is next — and answers it in
/// four colours. Which is loudest matters more than any of them on its own: the
/// call used to be one orange on both grounds, and on the light one it measured
/// 2.2 against the surface while a plain grey working mark measured 8.9. The
/// panel shouted about work and whispered the call, and nobody noticed for as
/// long as the rule lived only in the choosing.
///
/// Both cases are arithmetic on the numbers themselves rather than anything
/// drawn, because what they are about is the relation between them — and that
/// is exactly what an edit to any one colour breaks silently.
void main() {
  double channel(double value) => value <= 0.03928
      ? value / 12.92
      : math.pow((value + 0.055) / 1.055, 2.4).toDouble();

  double luminance(Color colour) =>
      0.2126 * channel(colour.r) +
      0.7152 * channel(colour.g) +
      0.0722 * channel(colour.b);

  double contrast(Color a, Color b) {
    final first = luminance(a), second = luminance(b);
    final high = math.max(first, second), low = math.min(first, second);
    return (high + 0.05) / (low + 0.05);
  }

  /// How far apart two colours stand in CIELAB — a net under the ladder, and
  /// nothing more than that.
  ///
  /// It was a rule for a few hours on 2026-09-14 and stopped being one the same
  /// day. The numbers here are the distance between the colours themselves,
  /// while what the owner sees is two marks as drawn: at fourteen points a
  /// stroke is about a pixel and a half, antialiasing mixes it with the ground,
  /// and most of the chroma goes with it — a slate and a green 37.6 apart here
  /// came out 30.7 apart drawn. Even measured drawn it does not predict him. He
  /// refused a blue against a green at 50 drawn on the light ground, and on the
  /// dark one he asked for a yellow that stands 32 from the call's orange over
  /// a violet that stood 96. A thin light stroke on a near-black ground keeps
  /// its colour; a thin dark stroke on a near-white one loses it. So the floor
  /// below sits low on purpose and stays there: it catches two tiers collapsed
  /// into one — a hex mistyped, a colour pasted twice — and leaves whether they
  /// read apart to the eye they are drawn for. A floor that moves whenever it
  /// binds holds nothing up. What they were chosen against is in
  /// `docs/records/2026-09-14-a-sign-for-every-state-the-panel-can-name-design.md`.
  List<double> lab(Color colour) {
    double toLinear(double value) => value <= 0.04045
        ? value / 12.92
        : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
    final r = toLinear(colour.r),
        g = toLinear(colour.g),
        b = toLinear(colour.b);
    final x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
    final y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    final z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
    double f(double t) =>
        t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
    final fx = f(x), fy = f(y), fz = f(z);
    return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
  }

  double apart(Color a, Color b) {
    final first = lab(a), second = lab(b);
    return math.sqrt(
      math.pow(first[0] - second[0], 2) +
          math.pow(first[1] - second[1], 2) +
          math.pow(first[2] - second[2], 2),
    );
  }

  /// What the quietest tier comes out as: the same two steps toward the surface
  /// the panel draws a sleeping row's mark with.
  Color resting(ThemeData theme) => Color.lerp(
    Color.lerp(
      theme.textTheme.bodySmall!.color,
      theme.colorScheme.surface,
      0.5,
    ),
    theme.colorScheme.surface,
    0.5,
  )!;

  for (final (name, theme) in [
    ('light', saqlumeTheme),
    ('dark', saqlumeDarkTheme),
  ]) {
    final ground = theme.colorScheme.surface;
    final ladder = {
      'calling': markCalling(theme.brightness),
      'waiting, seen': markWaitingSeen(theme.brightness),
      'the agent at work': markMoving(theme.brightness),
      'nobody': resting(theme),
    };

    /// On the dark ground only since 2026-11-13: the light theme's robots took
    /// the dark theme's hues, an orange call and a yellow wait, by the
    /// owner's word «я хочу, чтобы цвета были схожими: сделай оранжевый и
    /// желтый», and there the hue tells the tiers apart, the robot drawn in
    /// outline over a wash of its colour. The words of a call keep the deep
    /// orange that stood on the ladder, [callingWords].
    test('the $name column is loudest where the owner is wanted', () {
      final measured = [
        for (final colour in ladder.values) contrast(colour, ground),
      ];
      expect(
        measured,
        [...measured]..sort((a, b) => b.compareTo(a)),
        reason: 'a tier must never be louder than the one that outranks it',
      );
      // And the two ends are where they belong: a call carries across the
      // window, and a row nothing is happening in barely marks itself.
      expect(measured.first, greaterThan(5));
      expect(measured.last, lessThan(3));
    }, skip: theme.brightness == Brightness.light);

    test('the $name column wears the dark column\'s hues', () {
      double hue(Color colour) => HSLColor.fromColor(colour).hue;
      for (final (mark, dark) in [
        (markCalling, markCalling(Brightness.dark)),
        (markWaitingSeen, markWaitingSeen(Brightness.dark)),
      ]) {
        expect(
          (hue(mark(theme.brightness)) - hue(dark)).abs(),
          lessThan(12),
          reason: 'the light theme\'s robots wear the dark theme\'s hues',
        );
      }
    });

    test('the words of a $name call are louder than its mark', () {
      expect(
        contrast(callingWords(theme.brightness), ground),
        greaterThanOrEqualTo(contrast(markCalling(theme.brightness), ground)),
      );
      expect(contrast(callingWords(theme.brightness), ground), greaterThan(5));
    });

    test('no two marks of the $name column read as one colour', () {
      final entries = ladder.entries.toList();
      for (var i = 0; i < entries.length; i++) {
        for (var j = i + 1; j < entries.length; j++) {
          final first = entries[i], second = entries[j];
          final distance = apart(first.value, second.value);
          expect(
            distance,
            greaterThan(15),
            reason: '${first.key} and ${second.key} have collapsed into one',
          );
        }
      }
    });

    /// The two colours a section is named in, held to what they were chosen
    /// for: the owner's word of 2026-10-13, «давай названиям разделов дадим
    /// цвет: один для автоматических, другой для пользовательских», and his
    /// second, looking at the first pair on the dark panel: «синий сделай
    /// потемнее. пурпурный замени чем-нибудь другим». And his third, looking
    /// at the second: «поменяй цвета заголовков местами. бирюзовый сделай
    /// потемнее».
    ///
    /// Arithmetic on the numbers, like the ladder above and for its reason. A
    /// heading is a word on a section's ground, so the ground it is measured
    /// against is the section's, at both depths.
    group('the headings of the $name sections', () {
      final headings = {
        'the panel\'s': headingByThePanel(theme.brightness),
        'his': headingByTheOwner(theme.brightness),
      };
      final grounds = [sectionGround(theme, 0), sectionGround(theme, 1)];
      final quiet = Color.lerp(
        theme.textTheme.bodySmall!.color,
        theme.colorScheme.surface,
        0.5,
      )!;

      /// The floor stood at 3 until his third word took the panel's heading
      /// under it on the ground of a section inside a section: 2.8 there, on
      /// the dark panel. What is left is a net for a hex mistyped into the
      /// ground, and for a heading that outshouts a call: the words of one,
      /// since the light theme's calling mark went bright on 2026-11-13.
      test('are read on every ground, and under a call', () {
        for (final ground in grounds) {
          final call = contrast(callingWords(theme.brightness), ground);
          for (final MapEntry(key: whose, value: colour) in headings.entries) {
            final measured = contrast(colour, ground);
            expect(measured, greaterThan(2.5), reason: '$whose on $ground');
            expect(measured, lessThan(call), reason: '$whose on $ground');
          }
        }
      });

      /// The two were held to one loudness until he asked for the teal darker.
      /// What holds now is the side he chose: the sections the panel makes are
      /// most of the headings, and they are never the louder kind.
      test('the panel\'s is never the louder of the two', () {
        for (final ground in grounds) {
          final [panels, his] = [
            for (final colour in headings.values) contrast(colour, ground),
          ];
          expect(panels - his, lessThan(0.25), reason: 'on $ground');
        }
      });

      test('are two colours, and neither is the grey of a quiet word', () {
        final [panels, his] = headings.values.toList();
        expect(apart(panels, his), greaterThan(35));
        for (final MapEntry(key: whose, value: colour) in headings.entries) {
          expect(apart(colour, quiet), greaterThan(25), reason: whose);
        }
      });

      /// A heading is not a mark, and stands where no mark does. The floor is
      /// the mark column's own: it catches a heading given a mark's colour,
      /// and the red a name that failed is written in beside it.
      test('take the colour of no mark, and not the red of a failure', () {
        final taken = {
          ...ladder,
          'a failure': Color.lerp(theme.colorScheme.error, quiet, 0.5)!,
        };
        for (final MapEntry(key: whose, value: colour) in headings.entries) {
          for (final MapEntry(key: mark, value: other) in taken.entries) {
            expect(
              apart(colour, other),
              greaterThan(15),
              reason: '$whose and $mark',
            );
          }
        }
      });
    });
  }

  /// The steam over the cup at work, by the owner's word of 2026-10-14: «пар
  /// у чашки сделай серым». The grey of a quiet name on each ground, in no
  /// colour of its own, and still clear of the ground.
  test('the steam is grey and clear of the ground', () {
    for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
      final steam = markSteam(theme.brightness);
      final whose = '${theme.brightness}';
      final [_, a, b] = lab(steam);
      expect(math.sqrt(a * a + b * b), lessThan(4), reason: whose);
      expect(
        steam.toARGB32(),
        quieted(theme, theme.textTheme.bodySmall)!.color!.toARGB32(),
        reason: whose,
      );
      expect(
        contrast(steam, theme.colorScheme.surface),
        greaterThan(3),
        reason: whose,
      );
    }
  });
}
