import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart';

/// Which colour each section of the agents block is drawn in. See
/// `docs/records/2026-10-21-section-colours-design.md`.
void main() {
  SectionColourEntry owners(String name, String colour) =>
      SectionColourEntry(name: name, colour: colour);

  test('the set is grey, twelve around the wheel and the same twelve '
      'muted, read back by name', () {
    expect(SectionHue.values.map((hue) => hue.name), [
      'grey',
      'red',
      'orange',
      'yellow',
      'lime',
      'green',
      'teal',
      'sky',
      'blue',
      'indigo',
      'violet',
      'magenta',
      'pink',
      'mutedRed',
      'mutedOrange',
      'mutedYellow',
      'mutedLime',
      'mutedGreen',
      'mutedTeal',
      'mutedSky',
      'mutedBlue',
      'mutedIndigo',
      'mutedViolet',
      'mutedMagenta',
      'mutedPink',
    ]);
    expect(sectionHueNamed('green'), SectionHue.green);
    expect(sectionHueNamed('mutedGreen'), SectionHue.mutedGreen);
    expect(
      SectionHue.values.where((hue) => hue.muted).first,
      SectionHue.mutedRed,
    );
    expect(SectionHue.pink.muted, isFalse);
    expect(sectionHueNamed('rose'), isNull);
    expect(
      sectionHueColour(SectionHue.red, Brightness.dark),
      const Color(0xFFE5534B),
    );
    expect(
      sectionHueColour(SectionHue.pink, Brightness.light),
      const Color(0xFFCD1F64),
    );
  });

  /// «второй ряд — приглушённые, делай» (task 54, the owner, 2026-12-03),
  /// chosen from the sheet `palette-rows.png` in the task: the same hues and
  /// lightness with less colour.
  group('the muted row', () {
    // A section's ground in either theme, which its name stands on.
    final grounds = {
      for (final theme in [saqlumeDarkTheme, saqlumeTheme])
        theme.brightness: sectionGround(theme, 0),
    };
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    SectionHue own(SectionHue muted) =>
        SectionHue.values[muted.index - SectionHue.pink.index];

    test('each is its own hue with less colour, and stands from the panel '
        'as far as the first row asks', () {
      for (final MapEntry(key: brightness, value: ground) in grounds.entries) {
        final nearest = SectionHue.values
            .where((hue) => !hue.muted && hue != SectionHue.grey)
            .map((hue) => contrast(sectionHueColour(hue, brightness), ground))
            .reduce(math.min);
        for (final hue in SectionHue.values.where((hue) => hue.muted)) {
          final muted = HSLColor.fromColor(sectionHueColour(hue, brightness));
          final bright = HSLColor.fromColor(
            sectionHueColour(own(hue), brightness),
          );
          final why = '${hue.name} on $brightness';
          expect(muted.hue, closeTo(bright.hue, 2), reason: why);
          expect(
            muted.saturation,
            lessThan(bright.saturation * 0.6),
            reason: why,
          );
          expect(
            contrast(sectionHueColour(hue, brightness), ground),
            greaterThanOrEqualTo(nearest),
            reason: why,
          );
        }
      }
    });

    test('a section\'s colour in it is known for muted at every step, and '
        'no colour of the first row is', () {
      for (final brightness in Brightness.values) {
        for (var step = 0; step <= 10; step++) {
          for (final hue in SectionHue.values) {
            final colour = SectionPaint(
              hue: hue,
              step: step,
              byOwner: false,
            ).colour(brightness);
            expect(
              isMutedTint(colour),
              hue.muted,
              reason: '${hue.name} $step on $brightness',
            );
          }
        }
      }
      expect(isMutedTint(const Color(0xFF01837B)), isFalse);
    });
  });

  test('a section nobody coloured is grey', () {
    final paints = paintSections(
      top: const ['a', 'b'],
      parentOf: const {'a/x': 'a'},
      stored: const [],
    );

    for (final name in ['a', 'b', 'a/x']) {
      expect(paints[name]!.hue, SectionHue.grey);
      expect(paints[name]!.byOwner, isFalse);
    }
    expect(paints['a']!.step, 0);
    expect(paints['a/x']!.step, 1);
    expect(
      paints['a']!.colour(Brightness.dark),
      sectionHueColour(SectionHue.grey, Brightness.dark),
    );
  });

  test('the owner\'s colour holds at the top', () {
    final paints = paintSections(
      top: const ['a'],
      parentOf: const {},
      stored: [owners('a', 'green')],
    );

    expect(paints['a']!.hue, SectionHue.green);
    expect(paints['a']!.step, 0);
    expect(paints['a']!.byOwner, isTrue);
  });

  test('a nested section takes its parent\'s colour one step on', () {
    final paints = paintSections(
      top: const ['a'],
      parentOf: const {'a/x': 'a', 'a/x/y': 'a/x', 'agents_section:s1': 'a/x'},
      stored: [owners('a', 'teal')],
    );

    expect(paints['a/x']!.hue, SectionHue.teal);
    expect(paints['a/x']!.step, 1);
    expect(paints['a/x']!.byOwner, isFalse);
    expect(paints['a/x/y']!.step, 2);
    expect(paints['agents_section:s1']!.hue, SectionHue.teal);
    expect(paints['agents_section:s1']!.step, 2);
  });

  test('the owner\'s colour holds in a nested section, and its own '
      'children follow it', () {
    final paints = paintSections(
      top: const ['a'],
      parentOf: const {'a/x': 'a', 'a/x/y': 'a/x'},
      stored: [owners('a', 'teal'), owners('a/x', 'violet')],
    );

    expect(paints['a/x']!.hue, SectionHue.violet);
    expect(paints['a/x']!.step, 0);
    expect(paints['a/x']!.byOwner, isTrue);
    expect(paints['a/x/y']!.hue, SectionHue.violet);
    expect(paints['a/x/y']!.step, 1);
  });

  test('grey picked inside a coloured section holds, and its children '
      'follow it', () {
    final paints = paintSections(
      top: const ['a'],
      parentOf: const {'a/x': 'a', 'a/x/y': 'a/x'},
      stored: [owners('a', 'red'), owners('a/x', 'grey')],
    );

    expect(paints['a/x']!.hue, SectionHue.grey);
    expect(paints['a/x']!.step, 0);
    expect(paints['a/x']!.byOwner, isTrue);
    expect(paints['a/x/y']!.hue, SectionHue.grey);
    expect(paints['a/x/y']!.step, 1);
  });

  test('a section gone inside takes its parent\'s colour and gets its own '
      'back at the top', () {
    final stored = [owners('a', 'sky')];

    final inside = paintSections(
      top: const ['a'],
      parentOf: const {'b': 'a'},
      stored: stored,
    );
    expect(inside['b']!.hue, SectionHue.sky);
    expect(inside['b']!.step, 1);

    final back = paintSections(
      top: const ['a', 'b'],
      parentOf: const {},
      stored: [...stored, owners('b', 'pink')],
    );
    expect(back['b']!.hue, SectionHue.pink);
    expect(back['b']!.step, 0);
  });

  test('a key this build cannot name reads as nothing stored', () {
    final paints = paintSections(
      top: const ['a'],
      parentOf: const {},
      stored: [owners('a', 'rose')],
    );

    expect(paints['a']!.hue, SectionHue.grey);
    expect(paints['a']!.byOwner, isFalse);
  });

  test('a step is lighter on the dark ground and darker on the light one', () {
    const near = SectionPaint(hue: SectionHue.red, step: 0, byOwner: false);
    const far = SectionPaint(hue: SectionHue.red, step: 1, byOwner: false);

    expect(
      far.colour(Brightness.dark).computeLuminance(),
      greaterThan(near.colour(Brightness.dark).computeLuminance()),
    );
    expect(
      far.colour(Brightness.light).computeLuminance(),
      lessThan(near.colour(Brightness.light).computeLuminance()),
    );
    expect(
      near.colour(Brightness.dark),
      sectionHueColour(SectionHue.red, Brightness.dark),
    );
  });
}
