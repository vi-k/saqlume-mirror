import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/drawer_colour.dart'
    show consolePaint, tasksPaint, trackerTaskPaint;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart' show AgentMark;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart';

/// The contrast ratio of two opaque colours, as WCAG counts it.
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('the kinds of task wear the hues the owner chose (tasks 101 and '
      '115): sky, red, yellow', () {
    expect(trackerTypeHue(TrackerTaskType.feature), SectionHue.sky);
    expect(trackerTypeHue(TrackerTaskType.bug), SectionHue.red);
    expect(trackerTypeHue(TrackerTaskType.debt), SectionHue.yellow);
    for (final ground in Brightness.values) {
      for (final type in TrackerTaskType.values) {
        expect(
          trackerTypeColour(type, ground),
          sectionHueColour(trackerTypeHue(type), ground),
          reason: '$type on $ground',
        );
      }
    }
  });

  // «табы вкладок задач сделать небесного цвета, а таб Консоли - индиго»,
  // «цвет Задачи и Сейчас (сводка) - зелёным из палитры» (the owner's task
  // 115, 2026-12-05): a tracker task's sky stands apart from the
  // Conversation's tasks' green.
  test('the console is indigo, the tracker\'s tasks sky, the '
      'Conversation\'s tasks and Now green', () {
    expect(consolePaint.hue, SectionHue.indigo);
    expect(trackerTaskPaint.hue, SectionHue.sky);
    expect(tasksPaint.hue, SectionHue.green);
  });

  Future<void> pumpIn(WidgetTester tester, ThemeData theme, Widget child) =>
      tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Center(child: child)),
        ),
      );

  Color? inkIn(WidgetTester tester, String key) => tester
      .widget<AgentMark>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(AgentMark),
        ),
      )
      .color;

  for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
    final ground = theme.brightness;

    testWidgets('the filter, the card\'s sign and the choice wear each '
        'kind\'s colour ($ground)', (tester) async {
      await pumpIn(
        tester,
        theme,
        TrackerTypeFilter(hidden: const {}, onToggle: (_) {}),
      );
      for (final type in TrackerTaskType.values) {
        expect(
          inkIn(tester, 'tracker-filter-${type.name}'),
          trackerTypeColour(type, ground),
          reason: 'filter ${type.name}',
        );
      }

      await pumpIn(
        tester,
        theme,
        const TrackerTypeSign(type: TrackerTaskType.debt, keyPrefix: 'sign'),
      );
      expect(
        inkIn(tester, 'sign-debt'),
        trackerTypeColour(TrackerTaskType.debt, ground),
      );

      // The menu of «Type ▾» (task 160).
      await pumpIn(
        tester,
        theme,
        TrackerTypeMenu(
          type: TrackerTaskType.bug,
          keyPrefix: 'choice',
          onChoose: (_) {},
        ),
      );
      await tester.tap(find.byKey(const ValueKey('choice-type')));
      await tester.pumpAndSettle();
      for (final type in TrackerTaskType.values) {
        expect(
          inkIn(tester, 'choice-type-to-${type.name}'),
          trackerTypeColour(type, ground),
          reason: 'choice ${type.name}',
        );
      }
    });
  }

  test('each kind\'s sign stands off the panel\'s ground and the filter\'s '
      'lit ground', () {
    for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
      final surface = theme.colorScheme.surface;
      final lit = Color.alphaBlend(trackerLit(theme), surface);
      for (final type in TrackerTaskType.values) {
        for (final (name, ground) in [('surface', surface), ('lit', lit)]) {
          expect(
            contrast(trackerTypeColour(type, theme.brightness), ground),
            greaterThan(3.5),
            reason: '$type on ${theme.brightness} $name',
          );
        }
      }
    }
  });

  // «можем ли мы сделать значки задач больше? ... сравни с ромбиком» (the
  // owner's task 115, 2026-12-05): a sign wider than its cell by its margin
  // is drawn at its own size, its ink the cell's width, not squeezed.
  testWidgets("a kind's sign wider than its cell is not squeezed into it", (
    tester,
  ) async {
    const cell = Size(8, 16);
    const side = 8 + 2 * AgentMark.margin;
    await pumpIn(
      tester,
      saqlumeDarkTheme,
      const TrackerTypeSign(
        type: TrackerTaskType.bug,
        keyPrefix: 'sign',
        size: side,
        cell: cell,
      ),
    );
    final sign = find.byKey(const ValueKey('sign-bug'));
    expect(tester.getSize(sign), cell);
    final mark = find.descendant(of: sign, matching: find.byType(AgentMark));
    expect(tester.getSize(mark), const Size.square(side));
    expect(tester.getCenter(mark), tester.getCenter(sign));
  });
}
