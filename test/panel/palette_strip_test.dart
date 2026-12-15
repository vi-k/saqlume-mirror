import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart' show BlockAction;
import 'package:saqlume/panel/palette_strip.dart';

/// The palette's strip as each of its three places draws it: the agents'
/// card (no robot, «↺» or nothing), a handle's menu (the robot, «↺» or
/// nothing) and a block's card (the robot, the machine's triangle for the
/// charts, the incidents and the processes, «↺» or its place held).
void main() {
  final sign = (key: const Key('robot'), tooltip: 'robot', onPressed: () {});
  final triangle = (
    key: const Key('machine'),
    tooltip: 'machine',
    onPressed: () {},
  );
  final reset = (key: const Key('reset'), tooltip: 'reset', onPressed: () {});
  const orange = Color(0xFFE08A2C);

  Future<void> show(
    WidgetTester tester, {
    required bool robot,
    required bool withReset,
    bool machine = false,
    bool machineChosen = false,
    bool holdsResetPlace = false,
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Material(
        child: Align(
          alignment: Alignment.topLeft,
          child: PaletteStrip(
            place: ActOf.section,
            hueKey: (hue) => Key(hue.name),
            ringed: SectionHue.grey,
            onHue: (_) {},
            session: robot
                ? (sign: sign, colour: const Color(0xFF7A6FF0), chosen: false)
                : null,
            machine: machine
                ? (sign: triangle, colour: orange, chosen: machineChosen)
                : null,
            reset: withReset ? reset : null,
            holdsResetPlace: holdsResetPlace,
          ),
        ),
      ),
    ),
  );

  for (final (robot, machine, withReset, holdsResetPlace) in [
    (false, false, false, false),
    (false, false, true, false),
    (true, false, false, false),
    (true, false, true, false),
    (true, false, false, true),
    (true, true, false, true),
    (true, true, true, true),
    (false, true, false, false),
  ]) {
    testWidgets('robot $robot, triangle $machine, «↺» $withReset, its place '
        'held $holdsResetPlace: the first row in one line, and each muted '
        'colour under its own', (tester) async {
      await show(
        tester,
        robot: robot,
        machine: machine,
        withReset: withReset,
        holdsResetPlace: holdsResetPlace,
      );

      Rect cell(SectionHue hue) => tester.getRect(find.byKey(Key(hue.name)));
      final first = cell(SectionHue.grey);
      expect(first.size, BlockAction.size);
      if (robot) {
        final rect = tester.getRect(find.byKey(const Key('robot')));
        expect(rect.top, first.top);
        expect(rect.right, first.left);
      }
      if (machine) {
        // Under the robot, so that the first row stays as wide.
        final rect = tester.getRect(find.byKey(const Key('machine')));
        expect(rect.top, first.bottom);
        expect(rect.right, first.left);
      }
      if (withReset) {
        final rect = tester.getRect(find.byKey(const Key('reset')));
        expect(rect.top, first.top);
        expect(rect.left, cell(SectionHue.pink).right);
      }
      for (final hue in SectionHue.values) {
        if (!hue.muted) {
          expect(cell(hue).top, first.top, reason: hue.name);
          continue;
        }
        // «второй ряд — приглушённые» (task 54, the owner, 2026-12-03).
        final own = SectionHue.values[hue.index - SectionHue.pink.index];
        expect(cell(hue).left, cell(own).left, reason: hue.name);
        expect(cell(hue).top, cell(own).bottom, reason: hue.name);
      }
      // As wide as the first row: the second takes no room of its own, and
      // a held place keeps the width the «↺» would take.
      final cells =
          13 +
          (robot || machine ? 1 : 0) +
          (withReset || holdsResetPlace ? 1 : 0);
      expect(
        tester.getSize(find.byType(PaletteStrip)).width,
        BlockAction.size.width * cells,
      );
    });
  }

  testWidgets('the triangle stands on a ground of the machine\'s colour '
      'while the place wears it, and on none while it does not', (
    tester,
  ) async {
    Iterable<Color?> grounds() => tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byKey(const Key('machine')),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.color);
    final ground = orange.withValues(alpha: 0.25);

    await show(tester, robot: true, withReset: true, machine: true);
    expect(grounds(), isNot(contains(ground)));

    await show(
      tester,
      robot: true,
      withReset: true,
      machine: true,
      machineChosen: true,
    );
    expect(grounds(), contains(ground));
  });
}
