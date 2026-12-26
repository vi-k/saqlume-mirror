import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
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
import '../support/tracker_workflow_fixture.dart';

void main() {
  test('the kinds of task wear the hues the owner chose (tasks 101 and '
      '115): sky, red, yellow', () {
    expect(trackerTypeHue(null, TrackerTypeKey.feature), SectionHue.sky);
    expect(trackerTypeHue(null, TrackerTypeKey.bug), SectionHue.red);
    expect(trackerTypeHue(null, TrackerTypeKey.debt), SectionHue.yellow);
    for (final ground in Brightness.values) {
      for (final type in TrackerTypeKey.standard) {
        expect(
          trackerTypeColour(null, type, ground),
          sectionHueColour(trackerTypeHue(null, type), ground),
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
    ({AgentSign sign, Color? colour})? markOf(
      TrackerItem? item,
      Brightness g,
    ) => switch (trackerItemMark(item, null, g)) {
      final AgentMark mark => (sign: mark.sign, colour: mark.color),
      final TrackerTypeGlyph glyph => (
        sign: trackerTypeSign(glyph.workflow, glyph.type),
        colour: glyph.color,
      ),
      null => null,
      final other => throw StateError('$other'),
    };
    for (final ground in Brightness.values) {
      final violet = sectionHueColour(SectionHue.violet, ground);
      expect(trackerRoutineColour(ground), violet);
      // A repeating one wears its arrows, one of one run its alarm clock
      // (task 393).
      expect(markOf(live(1, routine: true), ground), (
        sign: AgentSign.repeat,
        colour: violet,
      ));
      expect(
        markOf(live(1, routine: true, rule: 'once 2026-12-20 09:00'), ground),
        (sign: AgentSign.alarm, colour: violet),
      );
      expect(markOf(closed(2, kind: 'routine'), ground), (
        sign: AgentSign.repeat,
        colour: violet,
      ));
      expect(markOf(closed(2, kind: 'routine', once: true), ground), (
        sign: AgentSign.alarm,
        colour: violet,
      ));
      expect(markOf(live(3, type: 'bug'), ground), (
        sign: AgentSign.bug,
        colour: trackerTypeColour(null, TrackerTypeKey.bug, ground),
      ));
      expect(markOf(closed(4, type: 'debt'), ground), (
        sign: AgentSign.debt,
        colour: trackerTypeColour(null, TrackerTypeKey.debt, ground),
      ), reason: 'a closed task\'s tab wears its kind too');
      expect(markOf(live(5), ground), isNull);
      expect(markOf(closed(6, kind: 'epic'), ground), isNull);
      expect(markOf(null, ground), isNull);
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
        TrackerTypeFilter(hidden: const {}, onToggle: (_) {}, workflow: null),
      );
      for (final type in TrackerTypeKey.standard) {
        expect(
          inkIn(tester, 'tracker-filter-${type.key}'),
          trackerTypeColour(null, type, ground),
          reason: 'filter ${type.key}',
        );
      }

      await pumpIn(
        tester,
        theme,
        const TrackerTypeSign(
          type: TrackerTypeKey.debt,
          workflow: null,
          keyPrefix: 'sign',
        ),
      );
      expect(
        inkIn(tester, 'sign-debt'),
        trackerTypeColour(null, TrackerTypeKey.debt, ground),
      );

      // The menu of «Type ▾» (task 160).
      await pumpIn(
        tester,
        theme,
        TrackerTypeMenu(
          type: TrackerTypeKey.bug,
          workflow: null,
          keyPrefix: 'choice',
          onChoose: (_) {},
        ),
      );
      await tester.tap(find.byKey(const ValueKey('choice-type')));
      await tester.pumpAndSettle();
      for (final type in TrackerTypeKey.standard) {
        expect(
          inkIn(tester, 'choice-type-to-${type.key}'),
          trackerTypeColour(null, type, ground),
          reason: 'choice ${type.key}',
        );
      }
    });
  }

  test('each kind\'s sign stands off the panel\'s ground and the filter\'s '
      'lit ground', () {
    for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
      final surface = theme.colorScheme.surface;
      final lit = Color.alphaBlend(trackerLit(theme), surface);
      for (final type in TrackerTypeKey.standard) {
        for (final (name, ground) in [('surface', surface), ('lit', lit)]) {
          expect(
            contrast(trackerTypeColour(null, type, theme.brightness), ground),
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
        type: TrackerTypeKey.bug,
        workflow: null,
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
    for (final (theme, kind, own) in [
      (saqlumeDarkTheme, RoutineKind.periodic, AgentSign.repeat),
      (saqlumeTheme, RoutineKind.once, AgentSign.alarm),
      (saqlumeDarkTheme, RoutineKind.manual, AgentSign.person),
    ]) {
      final turned = <TrackerTypeKey>[];
      await pumpIn(
        tester,
        theme,
        TrackerTypeSign(
          type: null,
          workflow: null,
          keyPrefix: 'sign',
          routine: true,
          routineKind: kind,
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
      // run (task 393), the person for one run by hand (task 522).
      expect(mark.sign, own);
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
      for (final type in TrackerTypeKey.standard) trackerTypeSign(null, type),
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

  // Task 424: a project's types say their signs and colours — of the
  // app's set, its own picture beside the type's file, a silhouette in the
  // type's colour —, and a task of a type the project has not wears the
  // warning sign, quiet.
  group('a project\'s types', () {
    TrackerWorkflowRef workflow(List<Map<String, Object?>> types) =>
        TrackerWorkflowRef.fromJson({
          'origin': 'project',
          'cycles': const {'task': [], 'epic': []},
          'types': types,
          'default_type': types.first['key'],
        });
    final project = workflow([
      trackerTypeJson('post', name: 'Post', sign: 'comment', colour: 'orange'),
      trackerTypeJson(
        'feature',
        name: 'Feature',
        sign: 'sparkles',
        colour: 'sky',
      ),
      // A type whose own picture did not pass: the helper names the file
      // but gives no icon.
      trackerTypeJson(
        'idea',
        sign: 'bulb.png',
        colour: 'green',
        offered: false,
      ),
      // Types with a file the list does not name.
      trackerTypeJson('chore', colour: 'teal', offered: false),
      trackerTypeJson('note', sign: 'rocket', colour: 'pink', offered: false),
    ]);

    test('a type wears the sign of the set its file names, in its colour; '
        'a picture with no icon, no sign or a word of none, the swatch', () {
      expect(trackerTypeSigns.length, 23);
      for (final MapEntry(:key, :value) in trackerTypeSigns.entries) {
        expect(value.name, key, reason: 'the set\'s word $key');
      }
      final post = TrackerTypeKey.fromWire('post')!;
      expect(trackerTypeSign(project, post), AgentSign.comment);
      expect(trackerTypeHue(project, post), SectionHue.orange);
      expect(
        trackerTypeColour(project, post, Brightness.dark),
        sectionHueColour(SectionHue.orange, Brightness.dark),
      );
      for (final (key, hue) in [
        ('idea', SectionHue.green),
        ('chore', SectionHue.teal),
        ('note', SectionHue.pink),
      ]) {
        final type = TrackerTypeKey.fromWire(key)!;
        expect(trackerTypeSign(project, type), AgentSign.swatch, reason: key);
        expect(trackerTypeHue(project, type), hue, reason: key);
        expect(trackerTypeLook(project, type).missing, isFalse, reason: key);
      }
      // A standard key the list does not have is a missing one too.
      for (final key in ['gone', 'bug']) {
        final look = trackerTypeLook(project, TrackerTypeKey.fromWire(key)!);
        expect(look.sign, AgentSign.warning, reason: key);
        expect(look.missing, isTrue, reason: key);
        for (final ground in Brightness.values) {
          expect(
            look.colour(ground),
            trackerTypeMissingColour(ground),
            reason: '$key on $ground',
          );
        }
      }
      // No list of types yet: the standard three as before.
      expect(trackerTypeSign(null, TrackerTypeKey.bug), AgentSign.bug);
      expect(
        trackerTypeSign(null, TrackerTypeKey.fromWire('post')!),
        AgentSign.swatch,
      );
    });

    // A key of the list no file gives comes as a type of no origin and no
    // cycle (`TrackerTypeBuild.noFile`): it is missing, as a key the list
    // has not. One whose own file does not apply is there and
    // wears its look (review 7 of task 424).
    test('a listed type no file gives is missing; one whose file does not '
        'apply wears its own look', () {
      final listed = workflow([
        trackerTypeJson('post', name: 'Post', sign: 'comment'),
        trackerTypeJson(
          'lost',
          offered: false,
          origin: null,
          problem: 'No file gives the type lost.',
          stages: null,
        ),
        trackerTypeJson(
          'broken',
          sign: 'comment',
          colour: 'pink',
          offered: false,
          problem: 'The last stage of the task cycle must be a gate.',
          stages: null,
        ),
      ]);
      final lost = trackerTypeLook(listed, TrackerTypeKey.fromWire('lost')!);
      expect(lost.sign, AgentSign.warning);
      expect(lost.missing, isTrue);
      final broken = trackerTypeLook(
        listed,
        TrackerTypeKey.fromWire('broken')!,
      );
      expect(broken.missing, isFalse);
      expect(broken.sign, AgentSign.comment);
      expect(broken.hue, SectionHue.pink);
    });

    testWidgets('a task of a type its project has not wears the quiet '
        'warning, its key and «no such type» under the pointer', (
      tester,
    ) async {
      final words = lookupAppLocalizations(const Locale('en'));
      final gone = TrackerTypeKey.fromWire('gone')!;
      for (final onChange in [null, (TrackerTypeKey _) {}]) {
        await pumpIn(
          tester,
          saqlumeDarkTheme,
          TrackerTypeSign(
            type: gone,
            workflow: project,
            keyPrefix: 'sign',
            onChange: onChange,
          ),
        );
        final mark = tester.widget<AgentMark>(find.byType(AgentMark));
        expect(mark.sign, AgentSign.warning);
        expect(mark.color, trackerTypeMissingColour(Brightness.dark));
        expect(
          tester.widget<Tooltip>(find.byType(Tooltip)).message,
          words.trackerTypeMissing('gone'),
        );
      }
      expect(words.trackerTypeMissing('gone'), 'gone: no such type');
      // The column of a row and an archived one's alike.
      await pumpIn(
        tester,
        saqlumeTheme,
        TrackerNumbered(
          number: 7,
          style: const TextStyle(fontSize: 13),
          typed: true,
          type: gone,
          workflow: project,
          child: const Text('Old'),
        ),
      );
      expect(
        tester.widget<AgentMark>(find.byType(AgentMark)).sign,
        AgentSign.warning,
      );
      expect(find.byTooltip(words.trackerTypeMissing('gone')), findsOneWidget);
    });

    // A press on a task's sign turns it to the next type of its project's
    // list, round again; a type the list does not offer, or none, to the
    // first; a project that offers none takes no press (task 424).
    test('a press turns a task to the next type its project offers', () {
      TrackerTypeKey key(String word) => TrackerTypeKey.fromWire(word)!;
      expect(trackerTypeChoices(project), [key('post'), key('feature')]);
      expect(trackerNextType(project, key('post')), key('feature'));
      expect(trackerNextType(project, key('feature')), key('post'));
      expect(trackerNextType(project, key('idea')), key('post'));
      expect(trackerNextType(project, key('gone')), key('post'));
      expect(trackerNextType(project, null), key('post'));
      expect(trackerTypeChoices(null), TrackerTypeKey.standard);
      expect(
        trackerNextType(null, TrackerTypeKey.debt),
        TrackerTypeKey.feature,
      );
      final none = workflow([
        trackerTypeJson('post', offered: false, stages: null),
      ]);
      expect(trackerTypeChoices(none), isEmpty);
      expect(trackerNextType(none, key('post')), isNull);
    });

    testWidgets("a task's sign says its type's name and turns it to the next "
        'in a press', (tester) async {
      final words = lookupAppLocalizations(const Locale('en'));
      final turned = <TrackerTypeKey>[];
      Future<void> pumpSign(TrackerTypeKey? type, TrackerWorkflowRef w) =>
          pumpIn(
            tester,
            saqlumeDarkTheme,
            TrackerTypeSign(
              type: type,
              workflow: w,
              keyPrefix: 'sign',
              onChange: turned.add,
            ),
          );
      var type = TrackerTypeKey.fromWire('post');
      for (var press = 0; press < 2; press++) {
        await pumpSign(type, project);
        await tester.tap(find.byType(PlainPress));
        await tester.pump();
        type = turned.last;
      }
      expect(turned.map((type) => type.key), ['feature', 'post']);
      expect(
        tester.widget<Tooltip>(find.byType(Tooltip)).message,
        words.trackerTypeTip('Feature'),
        reason: 'the sign stood for the feature when pressed last',
      );
      expect(words.trackerTypeTip('Post'), 'Post — press: next type');
      expect(
        lookupAppLocalizations(const Locale('ru')).trackerTypeTip('Пост'),
        'Пост — нажми: следующий тип',
      );

      // A project that offers no type: nothing to turn to.
      await pumpSign(
        TrackerTypeKey.fromWire('post'),
        workflow([trackerTypeJson('post', offered: false, stages: null)]),
      );
      expect(find.byType(PlainPress), findsNothing);
    });

    // A picture of its own: a PNG whose left half is opaque red and right
    // half clear, the type's colour taking its opacity alone.
    Future<Uint8List> png({required bool full}) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, full ? 16 : 8, 16),
        Paint()..color = const Color(0xFFFF0000),
      );
      final image = await recorder.endRecording().toImage(16, 16);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    }

    const side = 64.0;
    Future<void> pumpGlyph(
      WidgetTester tester,
      GlobalKey key,
      TrackerWorkflowRef workflow,
    ) => pumpIn(
      tester,
      saqlumeDarkTheme,
      RepaintBoundary(
        key: key,
        child: TrackerTypeGlyph(
          type: TrackerTypeKey.fromWire('post')!,
          workflow: workflow,
          size: side,
        ),
      ),
    );

    // The picture is read and decoded on the real loop: turn it till
    // [ready] says so.
    Future<void> settleReal(WidgetTester tester, bool Function() ready) async {
      for (var turn = 0; turn < 100 && !ready(); turn++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(ready(), isTrue, reason: 'the picture was drawn');
    }

    Future<ByteData> snap(WidgetTester tester, GlobalKey key) async =>
        (await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage();
          return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        }))!;

    Color pixel(ByteData data, int x, int y) {
      final at = (y * side.toInt() + x) * 4;
      return Color.fromARGB(
        data.getUint8(at + 3),
        data.getUint8(at),
        data.getUint8(at + 1),
        data.getUint8(at + 2),
      );
    }

    Map<String, Object?> iconJson(String path, {int size = 1, double at = 1}) =>
        {'path': path, 'size': size, 'modified': at};

    testWidgets('a PNG of its own is drawn in the type\'s colour, by its '
        'opacity, and drawn anew when its stamp changes', (tester) async {
      final folder = Directory.systemTemp.createTempSync('type-icon-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/megaphone.png');
      await tester.runAsync(
        () async => file.writeAsBytesSync(await png(full: false)),
      );
      TrackerWorkflowRef withIcon(double at) => workflow([
        trackerTypeJson(
          'post',
          sign: 'megaphone.png',
          icon: iconJson(file.path, at: at),
          colour: 'orange',
        ),
      ]);
      final key = GlobalKey();
      await pumpGlyph(tester, key, withIcon(1));
      bool drawn() =>
          find.byType(RawImage).evaluate().isNotEmpty &&
          tester.widget<RawImage>(find.byType(RawImage)).image != null;
      await settleReal(tester, drawn);
      final orange = sectionHueColour(SectionHue.orange, Brightness.dark);
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.color, orange);
      expect(image.colorBlendMode, BlendMode.srcIn);
      var data = await snap(tester, key);
      // Within the sign's margin: the picture's box is the cell less it.
      expect(pixel(data, 16, 32), orange, reason: 'the opaque half');
      expect(pixel(data, 48, 32).a, 0, reason: 'the clear half');
      expect(find.byType(AgentMark), findsNothing);

      // The file changed under the window, its stamp with it: read anew,
      // not the picture Flutter's cache keeps by its path.
      await tester.runAsync(
        () async => file.writeAsBytesSync(await png(full: true)),
      );
      await pumpGlyph(tester, key, withIcon(2));
      await settleReal(tester, drawn);
      for (var turn = 0; turn < 50; turn++) {
        data = await snap(tester, key);
        if (pixel(data, 48, 32).a != 0) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(pixel(data, 48, 32), orange, reason: 'the new picture is drawn');
    });

    testWidgets('an SVG of its own is drawn in the type\'s colour, and '
        'drawn anew when its stamp changes', (tester) async {
      final folder = Directory.systemTemp.createTempSync('type-icon-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/megaphone.svg');
      void draw(int width) => file.writeAsStringSync(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16">'
        '<rect x="0" y="0" width="$width" height="16" fill="#00ff00"/></svg>',
      );
      TrackerWorkflowRef withIcon(double at) => workflow([
        trackerTypeJson(
          'post',
          sign: 'megaphone.svg',
          icon: iconJson(file.path, at: at),
          colour: 'violet',
        ),
      ]);
      // Read and compiled on the real loop, in an isolate of its own: turn
      // it till the pixel at [x] is drawn, or give up.
      Future<ByteData> drawnAt(GlobalKey key, int x) async {
        late ByteData data;
        for (var turn = 0; turn < 100; turn++) {
          data = await snap(tester, key);
          if (pixel(data, x, 32).a != 0) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        return data;
      }

      draw(8);
      final key = GlobalKey();
      await pumpGlyph(tester, key, withIcon(1));
      final violet = sectionHueColour(SectionHue.violet, Brightness.dark);
      var data = await drawnAt(key, 16);
      expect(pixel(data, 16, 32), violet, reason: 'the drawn half');
      expect(pixel(data, 48, 32).a, 0, reason: 'the empty half');

      // Built again with the stamp as it was, it is the picture read once,
      // not the file read anew on each build.
      draw(16);
      await pumpGlyph(tester, key, withIcon(1));
      for (var turn = 0; turn < 10; turn++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      data = await snap(tester, key);
      expect(pixel(data, 48, 32).a, 0, reason: 'read once for its stamp');

      await pumpGlyph(tester, key, withIcon(2));
      data = await drawnAt(key, 48);
      expect(pixel(data, 48, 32), violet, reason: 'the new picture is drawn');
    });

    testWidgets('a picture that does not read is the swatch in the type\'s '
        'colour', (tester) async {
      final folder = Directory.systemTemp.createTempSync('type-icon-');
      addTearDown(() => folder.deleteSync(recursive: true));
      for (final name in ['gone.png', 'gone.svg']) {
        await pumpGlyph(
          tester,
          GlobalKey(),
          workflow([
            trackerTypeJson(
              'post',
              sign: name,
              icon: iconJson('${folder.path}/$name'),
              colour: 'orange',
            ),
          ]),
        );
        await settleReal(
          tester,
          () => find.byType(AgentMark).evaluate().isNotEmpty,
        );
        final mark = tester.widget<AgentMark>(find.byType(AgentMark));
        expect(mark.sign, AgentSign.swatch, reason: name);
        expect(
          mark.color,
          sectionHueColour(SectionHue.orange, Brightness.dark),
          reason: name,
        );
      }
    });
  });
}
