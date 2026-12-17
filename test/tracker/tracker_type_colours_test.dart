import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/drawer_colour.dart'
    show consolePaint, tasksPaint, trackerTaskPaint;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/shared/app_buttons.dart' show PlainPress;
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart';

import '../support/contrast.dart';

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

  // Task 324: a periodic task wears its alarm clock in the palette's violet
  // (the owner's answer «Б. Фиолетовый палитры»), open or closed, where a
  // task wears its kind's sign by its name (Ctrl-Tab); an item of no kind,
  // an epic and a release the list's.
  test('a periodic task\'s sign is its violet alarm clock, a task\'s its '
      'kind\'s, open or closed', () {
    TrackerItem live(
      int number, {
      String? type,
      bool routine = false,
      String? rule,
    }) => TrackerItem.fromJson({
      'number': number,
      'folder': '$number-pay',
      'is_epic': false,
      'title': 'Pay',
      'status': 'working',
      'order': 1024,
      'created': '2026-11-19 10:00',
      'entries': 0,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
      'type': ?type,
      'is_routine': routine,
      'routine': ?(rule == null
          ? null
          : {'status': 'open', 'runner': 'agent', 'rule': rule}),
    });
    TrackerItem closed(
      int number, {
      String kind = 'task',
      String? type,
      bool once = false,
    }) => TrackerArchiveRow.fromJson({
      'number': number,
      'kind': kind,
      'status': kind == 'task' ? 'done' : null,
      'title': 'Old $number',
      'epic': null,
      'path': '$number-old',
      'created': '2026-11-01T10:00:00+05:00',
      'closed': '2026-11-30T14:02:11+05:00',
      'commit': 'abc1234',
      'type': ?type,
      'once': ?(once ? true : null),
    }).toItem();
    for (final ground in Brightness.values) {
      final violet = sectionHueColour(SectionHue.violet, ground);
      expect(trackerRoutineColour(ground), violet);
      // A repeating one wears its arrows, one of one run its alarm clock
      // (task 393).
      expect(trackerItemSign(live(1, routine: true), ground), (
        sign: AgentSign.repeat,
        colour: violet,
      ));
      expect(
        trackerItemSign(
          live(1, routine: true, rule: 'once 2026-12-20 09:00'),
          ground,
        ),
        (sign: AgentSign.alarm, colour: violet),
      );
      expect(trackerItemSign(closed(2, kind: 'routine'), ground), (
        sign: AgentSign.repeat,
        colour: violet,
      ));
      expect(trackerItemSign(closed(2, kind: 'routine', once: true), ground), (
        sign: AgentSign.alarm,
        colour: violet,
      ));
      expect(trackerItemSign(live(3, type: 'bug'), ground), (
        sign: AgentSign.bug,
        colour: trackerTypeColour(TrackerTaskType.bug, ground),
      ));
      expect(trackerItemSign(closed(4, type: 'debt'), ground), (
        sign: AgentSign.debt,
        colour: trackerTypeColour(TrackerTaskType.debt, ground),
      ), reason: 'a closed task\'s tab wears its kind too');
      expect(trackerItemSign(live(5), ground), isNull);
      expect(trackerItemSign(closed(6, kind: 'epic'), ground), isNull);
      expect(trackerItemSign(null, ground), isNull);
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

  // Task 324: on the plate over a console a periodic task wears its alarm
  // clock, which takes no press: a periodic task has no kind to turn.
  testWidgets('a periodic task\'s sign on a plate is its violet sign of its '
      'rule\'s kind and takes no press', (tester) async {
    for (final (theme, once) in [
      (saqlumeDarkTheme, false),
      (saqlumeTheme, true),
    ]) {
      final turned = <TrackerTaskType>[];
      await pumpIn(
        tester,
        theme,
        TrackerTypeSign(
          type: null,
          keyPrefix: 'sign',
          routine: true,
          once: once,
          onChange: turned.add,
        ),
      );
      await tester.pumpAndSettle();
      final sign = find.byKey(const ValueKey('sign-periodic'));
      expect(sign, findsOneWidget);
      final mark = tester.widget<AgentMark>(
        find.descendant(of: sign, matching: find.byType(AgentMark)),
      );
      // Arrows round for a repeating one, the alarm clock for one of one
      // run (task 393).
      expect(mark.sign, once ? AgentSign.alarm : AgentSign.repeat);
      expect(mark.color, trackerRoutineColour(theme.brightness));
      expect(
        find.descendant(of: sign, matching: find.byType(Opacity)),
        findsNothing,
        reason: 'not the pale sign of a task of no kind',
      );
      expect(find.byType(PlainPress), findsNothing);
      await tester.tap(sign);
      await tester.pump();
      expect(turned, isEmpty);
      expect(
        tester.widget<Tooltip>(find.byType(Tooltip)).message,
        lookupAppLocalizations(const Locale('en')).trackerRoutineSign,
      );
    }
  });

  // «увеличь все до полного поля» (the owner, task 324, 2026-12-14): every
  // sign of the kinds' column inks its whole box, as the bug does, about its
  // middle; the wrench of a row's button keeps its size.
  testWidgets('the kinds\' signs and the alarm clock fill their box, the '
      'buttons\' wrench does not', (tester) async {
    const side = 200.0;
    Future<Rect> inkOf(AgentSign sign) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: AgentMark(sign, size: side, color: const Color(0xFF000000)),
          ),
        ),
      );
      return (await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var (left, top, right, bottom) = (image.width, image.height, -1, -1);
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            if (data.getUint8((y * image.width + x) * 4 + 3) > 40) {
              left = math.min(left, x);
              right = math.max(right, x);
              top = math.min(top, y);
              bottom = math.max(bottom, y);
            }
          }
        }
        return Rect.fromLTRB(
          left.toDouble(),
          top.toDouble(),
          right + 1.0,
          bottom + 1.0,
        );
      }))!;
    }

    for (final sign in [
      for (final type in TrackerTaskType.values) trackerTypeSign(type),
      AgentSign.alarm,
      // A repeating routine's arrows (task 393).
      AgentSign.repeat,
    ]) {
      final ink = await inkOf(sign);
      expect(
        math.max(ink.width, ink.height),
        greaterThanOrEqualTo(side * 0.97),
        reason: '$sign fills its box: $ink',
      );
      expect(
        (ink.center - const Offset(side / 2, side / 2)).distance,
        lessThan(side * 0.03),
        reason: '$sign about its middle: $ink',
      );
    }
    // The arrows of a repeating routine fill it from within: drawn as they
    // are, their heads went past its top and bottom (task 393).
    final arrows = await inkOf(AgentSign.repeat);
    expect(
      arrows.top > 0 && arrows.bottom < side,
      isTrue,
      reason: 'the arrows within their box: $arrows',
    );
    expect(
      (await inkOf(AgentSign.wrench)).width,
      lessThan(side * 0.85),
      reason: 'a row\'s button keeps the wrench of its size',
    );
  });

  test('a periodic task\'s violet stands off the panel\'s ground', () {
    for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
      final surface = theme.colorScheme.surface;
      final lit = Color.alphaBlend(trackerLit(theme), surface);
      for (final (name, ground) in [('surface', surface), ('lit', lit)]) {
        expect(
          contrast(trackerRoutineColour(theme.brightness), ground),
          greaterThan(3.5),
          reason: '${theme.brightness} $name',
        );
      }
    }
  });
}
