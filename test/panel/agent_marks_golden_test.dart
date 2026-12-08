@Tags(['macos'])
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/compact_block.dart';

/// Every sign of the mark column, large and at the size the panel draws them,
/// in the colours the panel draws them in and on both grounds; and under them
/// the buttons of a row, the controls of a section's heading, the kinds of a
/// section, the modes of the Sleep block and the signs of the Devices block,
/// in theirs.
///
/// The panel's own goldens cannot hold a sign: they are taken with no icon font
/// loaded, so a Material glyph arrives in them as a square. The signs the
/// column draws now are paths of our own, and this picture is what says a path
/// still draws the thing the owner chose.
void main() {
  testWidgets('the signs of the mark column and the buttons', (tester) async {
    tester.view.physicalSize = const Size(920, 1736);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget ground(ThemeData theme) {
      final resting = quietedFurther(theme, theme.textTheme.bodySmall)!.color!;
      final moving = markMoving(theme.brightness);
      Widget Function(double) mark(
        AgentSign sign,
        Color colour, [
        Color? accent,
      ]) =>
          (size) => AgentMark(
            sign,
            color: colour,
            accent: accent,
            // Only the calling robots read it.
            lamp: markLamp(theme.brightness),
            size: size,
          );
      final signs = [
        mark(AgentSign.cup, moving, markLamp(theme.brightness)),
        mark(
          AgentSign.ringing,
          markCalling(theme.brightness),
          markRings(theme.brightness),
        ),
        mark(
          AgentSign.waiting,
          markWaitingSeen(theme.brightness),
          markDrop(theme.brightness),
        ),
        mark(
          AgentSign.failedRinging,
          markFailed(theme.colorScheme),
          markFailedRings(theme.colorScheme),
        ),
        mark(
          AgentSign.failed,
          markFailedSeen(theme.colorScheme),
          markDrop(theme.brightness),
        ),
        mark(
          AgentSign.asleep,
          markSleeping(theme.brightness),
          markDropAsleep(theme.brightness),
        ),
        mark(AgentSign.windowed, moving, markLamp(theme.brightness)),
        mark(
          AgentSign.windowedRinging,
          markCalling(theme.brightness),
          markRings(theme.brightness),
        ),
        mark(AgentSign.ended, resting),
        mark(AgentSign.stuck, moving),
        mark(
          AgentSign.unwatched,
          resting,
          quieted(theme, theme.textTheme.bodySmall)!.color,
        ),
      ];
      // The buttons of a row, in the order the row lays them out.
      final button = theme.colorScheme.onSurfaceVariant;
      final buttons = [
        mark(AgentSign.tag, button),
        mark(AgentSign.tick, button),
        mark(AgentSign.unwatched, button),
        mark(AgentSign.cup, button),
        mark(AgentSign.power, theme.colorScheme.error),
        // And a process's pin, while it is not pinned and once it is.
        mark(AgentSign.pin, button),
        mark(AgentSign.pinned, button),
      ];
      // The controls of a section's heading, and its fold mark both ways.
      final control = quieted(theme, theme.textTheme.labelSmall)!.color!;
      final words = quieted(theme, theme.textTheme.bodySmall)!.color!;
      final heading = [
        mark(AgentSign.up, control),
        mark(AgentSign.down, control),
        mark(AgentSign.eyeShut, control),
        mark(AgentSign.eye, control),
        (double size) => FoldMark(folded: false, color: words, size: size),
        (double size) => FoldMark(folded: true, color: words, size: size),
      ];
      // What kind of section it is, in the colour of its name: a folder, one
      // of the owner's, what a program started.
      final sections = [
        mark(AgentSign.folder, headingByThePanel(theme.brightness)),
        mark(AgentSign.tag, headingByTheOwner(theme.brightness)),
        mark(AgentSign.gear, headingByThePanel(theme.brightness)),
        // And what stands above them all: a terminal of the window, at its
        // prompt and while it runs something.
        mark(AgentSign.shell, resting),
        mark(AgentSign.shell, moving),
      ];
      // The modes of the Sleep block, the middle one the answer, and the lid
      // held, at the size the block draws them.
      final sleep = [
        mark(AgentSign.robotAsleep, button),
        mark(AgentSign.robot, theme.colorScheme.primary),
        mark(AgentSign.robotStaring, button),
        mark(AgentSign.lid, theme.colorScheme.error),
      ];
      // The column of the Devices block in the colours it wears there — a link
      // crossed out at the weight of the small print — and the buttons of its
      // rows.
      final devices = [
        mark(AgentSign.plug, moving),
        mark(AgentSign.plugCrossed, resting, words),
        mark(AgentSign.wifi, moving),
        mark(AgentSign.wifiCrossed, resting, words),
        mark(AgentSign.radio, moving),
        mark(AgentSign.padlock, markCalling(theme.brightness)),
        mark(AgentSign.warning, theme.colorScheme.error),
      ];
      final deviceButtons = [
        mark(AgentSign.cross, button),
        mark(AgentSign.play, button),
        mark(AgentSign.copy, button),
        mark(AgentSign.link, button),
        mark(AgentSign.wrench, button),
        mark(AgentSign.magnifier, button),
        mark(AgentSign.eraser, theme.colorScheme.error),
      ];
      // The panel's and the window's own buttons: a block larger and
      // smaller, the settings, the clock of what is no longer fresh, and a
      // section of his own, new.
      final chrome = [
        mark(AgentSign.larger, control),
        mark(AgentSign.smaller, control),
        mark(AgentSign.more, control),
        mark(AgentSign.sliders, button),
        mark(AgentSign.clock, theme.colorScheme.error),
        mark(AgentSign.plus, words),
      ];
      // The window's own: its notices and its alerts, what a chart means,
      // renaming and deleting a section, and the order of blocks.
      final window = [
        mark(AgentSign.error, theme.colorScheme.error),
        mark(AgentSign.mismatch, theme.colorScheme.error),
        mark(AgentSign.tickRing, button),
        mark(AgentSign.pauseRing, button),
        mark(AgentSign.info, button),
        mark(AgentSign.pencil, button),
        mark(AgentSign.bin, button),
        mark(AgentSign.grip, button),
        mark(AgentSign.hourglass, button),
      ];
      return ColoredBox(
        color: theme.colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (index, (row, small)) in [
                (signs, 14.0),
                (buttons, 14.0),
                (heading, 14.0),
                (sections, 14.0),
                (sleep, 18.0),
                (devices, 14.0),
                (deviceButtons, 14.0),
                (chrome, 14.0),
                (window, 18.0),
              ].indexed) ...[
                if (index > 0) const SizedBox(height: 12),
                Row(
                  children: [
                    for (final drawn in row) ...[
                      drawn(56),
                      const SizedBox(width: 24),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (final drawn in row) ...[
                      drawn(small),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [ground(saqlumeDarkTheme), ground(saqlumeTheme)],
          ),
        ),
      ),
    );

    await expectLater(
      find.byType(Align),
      matchesGoldenFile('../goldens/agent-marks.png'),
    );
  });

  /// The state signs again under the cup style, in the colours the panel draws
  /// them in: the mark column's, and the Sleep block's eyed cups.
  testWidgets('the cups of the mark column and of the Sleep block', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget ground(ThemeData theme) {
      final brightness = theme.brightness;
      final resting = quietedFurther(theme, theme.textTheme.bodySmall)!.color!;
      final moving = markMoving(brightness);
      Widget Function(double) mark(
        AgentSign sign,
        Color colour, [
        Color? accent,
      ]) =>
          (size) => AgentMark(
            sign,
            color: colour,
            accent: accent,
            steam: markSteam(brightness),
            size: size,
          );
      final states = [
        mark(AgentSign.cup, moving),
        mark(AgentSign.ringing, markCalling(brightness), markRings(brightness)),
        mark(
          AgentSign.unwatched,
          resting,
          quieted(theme, theme.textTheme.bodySmall)!.color,
        ),
        mark(AgentSign.stuck, moving),
        mark(AgentSign.windowed, moving),
        mark(
          AgentSign.windowedRinging,
          markCalling(brightness),
          markRings(brightness),
        ),
        mark(
          AgentSign.waiting,
          markWaitingSeen(brightness),
          markDrop(brightness),
        ),
        mark(
          AgentSign.asleep,
          markSleeping(brightness),
          markDropAsleep(brightness),
        ),
        mark(AgentSign.ended, resting),
      ];
      final button = theme.colorScheme.onSurfaceVariant;
      final sleep = [
        mark(AgentSign.robotAsleep, button),
        mark(AgentSign.robot, theme.colorScheme.primary),
        mark(AgentSign.robotStaring, button),
        mark(AgentSign.lid, theme.colorScheme.error),
      ];
      return ColoredBox(
        color: theme.colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (index, row) in [states, sleep].indexed) ...[
                if (index > 0) const SizedBox(height: 12),
                for (final size in [44.0, 14.0]) ...[
                  Row(
                    children: [
                      for (final drawn in row) ...[
                        drawn(size),
                        const SizedBox(width: 12),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SignStyleScope(
          style: SignStyle.cups,
          child: Align(
            alignment: Alignment.topLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [ground(saqlumeDarkTheme), ground(saqlumeTheme)],
            ),
          ),
        ),
      ),
    );

    await expectLater(
      find.byType(Align),
      matchesGoldenFile('../goldens/cup-marks.png'),
    );
  });

  /// A held block over another, four times as large, on both grounds: the
  /// frame with a cluster at the right end of its top edge and another at the
  /// left end of its bottom edge, hanging over what is below, and on its
  /// section the top cluster alone.
  /// The sizes are thrown at each frost, so the picture throws them from one
  /// seed.
  // The owner, 2026-10-29: «в меню роботы больше, чем обычные значки.
  // хороши бы и чашки тоже увеличить». At 168 points a point is a unit of the
  // square: the cup's rim, at 92 in the rows' cups, stands near 61 in the
  // Sleep block's, and the lidded cup's bottom no lower than the square's.
  testWidgets('the Sleep block cups stand as big as its robots', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(168, 168);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const ink = Color(0xFFFFFFFF);
    Future<bool> inkedAt(AgentSign sign, Offset at) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SignStyleScope(
            style: SignStyle.cups,
            child: SignMotion.still(
              child: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                  key: key,
                  child: ColoredBox(
                    color: const Color(0xFF000000),
                    child: AgentMark(sign, color: ink, size: 168),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        return image.toByteData();
      });
      final i = (at.dy.round() * 168 + at.dx.round()) * 4;
      return bytes!.getUint8(i) > 200;
    }

    // The rim, its middle over the eyes, 61 - 37 down the square.
    for (final sign in [
      AgentSign.robotAsleep,
      AgentSign.robot,
      AgentSign.robotStaring,
    ]) {
      expect(
        await inkedAt(sign, const Offset(60, 24)),
        isTrue,
        reason: '$sign',
      );
      expect(
        await inkedAt(sign, const Offset(60, 55)),
        isFalse,
        reason: '$sign',
      );
    }
    // The lidded cup's bottom, at 121 + 69 * 1.15 of the square.
    expect(await inkedAt(AgentSign.lid, const Offset(60, 163)), isTrue);
  });

  testWidgets('the icicles of a held block', (tester) async {
    tester.view.physicalSize = const Size(640, 1152);
    tester.view.devicePixelRatio = 4;
    addTearDown(tester.view.reset);
    Icicles.dice = () => math.Random(7);
    addTearDown(() => Icicles.dice = math.Random.new);

    Widget ground(ThemeData theme) => Theme(
      data: theme,
      child: Material(
        color: theme.colorScheme.surface,
        child: const Padding(
          padding: EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CompactBlock(
                title: 'Held',
                empty: 'a',
                framed: true,
                rows: [
                  CompactSection(
                    id: 'held',
                    label: 'section',
                    entries: [CompactRow(label: 'row')],
                  ),
                ],
              ),
              CompactBlock(title: 'Below', empty: 'b', rows: []),
            ],
          ),
        ),
      ),
    );

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          key: const Key('held-block'),
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 160,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [ground(saqlumeDarkTheme), ground(saqlumeTheme)],
            ),
          ),
        ),
      ),
    );

    await expectLater(
      find.byKey(const Key('held-block')),
      matchesGoldenFile('../goldens/held-block.png'),
    );
  });
}
