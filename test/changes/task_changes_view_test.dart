import 'dart:async';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/picture_place.dart';
import 'package:saqlume/changes/picture_view.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/changes_beside.dart';
import '../support/golden_clock.dart';
import '../support/task_changes_fakes.dart';

void main() {
  late FakeChanges helper;
  late List<ChangesSpot> spots;
  late TaskChangesBook book;
  late ValueNotifier<bool> listed;
  late ValueNotifier<PictureView> pictureView;
  final grid = find.byType(MdGridView);
  Finder key(String name) => find.byKey(ValueKey('changes-$name'));

  setUp(() {
    helper = FakeChanges();
    spots = [];
    listed = ValueNotifier(true);
    pictureView = ValueNotifier(PictureView.diff);
  });

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(1000, 600),
    Brightness brightness = Brightness.light,
    Locale locale = const Locale('en'),
    ChangesSpot spot = const ChangesSpot(),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    book = helper.book(spot: spot);
    addTearDown(book.dispose);
    await withClock(Clock.fixed(edgeTime(5)), () async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          theme: brightness == Brightness.dark
              ? dashboardDarkTheme
              : dashboardLightTheme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ChangesBeside(
            book: book,
            stageName: (stage) => stage == 'trial' ? 'Trial' : stage,
            onSpot: spots.add,
            listed: listed,
            pictureView: pictureView,
            onPictureView: (view) => pictureView.value = view,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
    });
  }

  /// The words of the row [name], as they stand.
  String said(WidgetTester tester, String name) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: key(name), matching: find.byType(Text)),
    ))
      text.data ?? text.textSpan!.toPlainText(),
  ].join('|');

  Future<void> press(WidgetTester tester, String name) async {
    await tester.tap(key(name), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump(Duration.zero);
  }

  testWidgets('the parts of the work are named by what they follow, with '
      'their counts', (tester) async {
    await show(tester);
    expect(said(tester, 'part-whole'), 'The whole task|3 · +60 −3');
    expect(said(tester, 'part-uncommitted'), 'Uncommitted|1 · +2');
    expect(said(tester, 'part-1'), 'Before the design review|1 · +10');
    expect(said(tester, 'part-2'), 'After design review 1|2 · +20 −1');
    expect(said(tester, 'part-3'), startsWith('After the return · Trial|, '));
    expect(
      find.descendant(of: key('files'), matching: find.text('Files · 2')),
      findsOneWidget,
    );
  });

  testWidgets('why a task of several repositories has no code', (tester) async {
    final none = {...summaryJson(), 'code': false, 'copy': null};
    helper.summary = none;
    await show(tester);
    expect(find.textContaining('has no git'), findsOneWidget);
    helper.summary = {...none, 'unnamed': true};
    helper.moved();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(Duration.zero);
    expect(find.textContaining('has no git'), findsNothing);
    expect(find.textContaining('is not named yet'), findsOneWidget);
    helper.summary = {...none, 'unnamed': true, 'closed': true};
    helper.moved();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(Duration.zero);
    expect(find.textContaining('was never named'), findsOneWidget);
  });

  testWidgets("the part after the owner's comments is named by them", (
    tester,
  ) async {
    helper.summary = summaryJson(boundaries: 6);
    await show(tester);
    expect(said(tester, 'part-6'), startsWith('After the comments · '));
  });

  for (final (name, beside) in const [
    ('beside the list', true),
    ('with the panel folded', false),
  ]) {
    testWidgets('what the helper knew is shown with a mark that the answer is '
        'on its way, which moves nothing as it goes: $name', (tester) async {
      helper
        ..kept = summaryJson()
        ..working = Completer();
      listed.value = beside;
      await show(tester);
      await tester.pump();
      expect(key('awaiting'), findsOneWidget);
      expect(find.byType(MdGridView), findsOneWidget);
      final place = tester.getRect(grid);
      helper.working!.complete();
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(key('awaiting'), findsNothing);
      expect(tester.getRect(grid), place);
    });
  }

  testWidgets('a line stands between the parts and the files', (tester) async {
    await show(tester);
    final rule = tester.getRect(key('parts-rule'));
    expect(rule.top, tester.getRect(key('parts')).bottom);
    expect(rule.bottom, lessThanOrEqualTo(tester.getRect(key('files')).top));
  });

  testWidgets('a part and a file pressed are shown, the place told to be '
      'kept', (tester) async {
    helper.rows['2-3'] = [
      changedFile('lib/a.dart', old: 'old', now: 'new'),
      changedFile('lib/c.dart', status: 'deleted', old: 'gone')..remove('new'),
    ];
    await show(tester);
    await press(tester, 'part-2');
    expect(said(tester, 'path'), 'a.dart  lib');
    expect(mdGridDrawn(tester, grid), ['text of old', 'text of new']);
    await press(tester, 'file-lib/c.dart');
    expect(mdGridDrawn(tester, grid), ['text of gone']);
    expect(spots.last.written, book.spot.written);
    expect(ChangesSpot.parse(spots.last.written).file, 'lib/c.dart');
  });

  testWidgets('what became of a file is a letter and its colour, in the list '
      'and over the file open', (tester) async {
    helper.rows['1-null'] = [
      changedFile('design.md', status: 'added', added: 321)
        ..['document'] = true,
      changedFile('lib/a.dart', old: 'old', now: 'new', added: 3),
      changedFile('lib/c.dart', status: 'deleted', added: 0, removed: 9),
    ];
    await show(tester);
    expect(said(tester, 'file-task:design.md'), 'design.md|+321|A');
    expect(said(tester, 'file-lib/a.dart'), 'a.dart  lib|+3|M');
    expect(said(tester, 'file-lib/c.dart'), 'c.dart  lib|−9|D');

    Finder over(String word) => find.descendant(
      of: find.ancestor(of: key('path'), matching: find.byType(Row)).first,
      matching: find.text(word),
    );
    await press(tester, 'file-task:design.md');
    expect(over('A'), findsOneWidget);
    Color? named() => tester
        .widget<Text>(
          find.descendant(of: key('path'), matching: find.byType(Text)),
        )
        .textSpan!
        .getSpanForPosition(const TextPosition(offset: 0))!
        .style!
        .color;
    final added = named();
    expect(
      added,
      tester.widget<Text>(key('sign-task:design.md').first).style!.color,
    );
    await press(tester, 'file-lib/a.dart');
    expect(over('M'), findsOneWidget);
    expect(named(), isNot(added));
  });

  group('a picture', () {
    String worded(WidgetTester tester, String name) =>
        tester.widget<Text>(key(name)).data!;

    /// A picture [width] by [height] of one colour.
    Future<List<int>> png(int width, int height) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFF3366CC), BlendMode.src);
      final image = await recorder.endRecording().toImage(width, height);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes!.buffer.asUint8List();
    }

    /// Lets the engine read the pictures, and the isolate compare them.
    Future<void> answered(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
    }

    Future<void> open(
      WidgetTester tester, {
      List<int>? old,
      required List<int> now,
      Size size = const Size(1000, 600),
    }) async {
      helper.rows['1-null'] = [
        changedFile(
          'a.png',
          status: old == null ? 'added' : 'modified',
          old: old == null ? null : 'p1',
          now: 'p2',
        )..['binary'] = true,
      ];
      helper.texts['p1'] = old;
      helper.texts['p2'] = now;
      await show(tester, size: size);
      await answered(tester);
    }

    Size drawn(WidgetTester tester, String side) => tester.getSize(
      find.descendant(
        of: key('picture-$side'),
        matching: find.byType(RawImage),
      ),
    );

    testWidgets('stands as it was beside what it is, at one scale', (
      tester,
    ) async {
      final (old, now) = (await tester.runAsync(
        () async => (await png(1200, 100), await png(600, 200)),
      ))!;
      pictureView.value = PictureView.side;
      await open(tester, old: old, now: now);
      expect(
        worded(tester, 'picture-sizes'),
        startsWith('1200 × 100 → 600 × 200 · '),
      );
      expect(worded(tester, 'picture-name-old'), 'Before');
      expect(worded(tester, 'picture-name-now'), 'After');
      final was = drawn(tester, 'old'), then = drawn(tester, 'now');
      expect(was.width, lessThan(400));
      expect(was.width, moreOrLessEquals(then.width * 2, epsilon: 0.01));
      expect(was.height, moreOrLessEquals(then.height / 2, epsilon: 0.01));
      expect(
        tester.getTopLeft(key('picture-old')).dy,
        tester.getTopLeft(key('picture-now')).dy,
      );

      // Zoomed and moved together.
      final views = tester
          .widgetList<InteractiveViewer>(find.byType(InteractiveViewer))
          .toList();
      expect(views, hasLength(2));
      expect(
        views.first.transformationController,
        same(views.last.transformationController),
      );
    });

    testWidgets('one over the other in a narrow place', (tester) async {
      final bytes = (await tester.runAsync(() => png(40, 20)))!;
      pictureView.value = PictureView.side;
      await open(tester, old: bytes, now: bytes, size: const Size(760, 500));
      expect(
        tester.getTopLeft(key('picture-old')).dy,
        lessThan(tester.getTopLeft(key('picture-now')).dy),
      );
      expect(drawn(tester, 'old'), const Size(40, 20));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new one alone, and one that does not read says so', (
      tester,
    ) async {
      final bytes = (await tester.runAsync(() => png(40, 20)))!;
      await open(tester, now: bytes);
      expect(key('picture-old'), findsNothing);
      expect(worded(tester, 'picture-sizes'), startsWith('40 × 20 · '));
      expect(key('picture-view-diff'), findsNothing);

      await open(tester, now: [1, 2, 3]);
      expect(
        find.descendant(
          of: key('picture-now'),
          matching: find.textContaining('cannot be shown'),
        ),
        findsOneWidget,
      );
    });

    group('and the keys', () {
      late List<int> was, then;
      setUp(() {
        helper.rows['1-null'] = [
          changedFile('a.dart', old: 'v1', now: 'v2'),
          changedFile('b.png', old: 'p1', now: 'p2')..['binary'] = true,
          changedFile('c.dart', old: 'v1', now: 'v2'),
        ];
      });

      Future<void> open(WidgetTester tester, {ChangesSpot? spot}) async {
        (was, then) = (await tester.runAsync(
          () async => (await png(40, 20), await png(40, 30)),
        ))!;
        helper.texts['p1'] = was;
        helper.texts['p2'] = then;
        await show(tester, spot: spot ?? const ChangesSpot());
        await answered(tester);
      }

      Future<void> space(WidgetTester tester) async {
        await tester.sendKeyEvent(
          LogicalKeyboardKey.space,
          physicalKey: PhysicalKeyboardKey.space,
        );
        await tester.pump();
      }

      testWidgets('the space turns one opened from the list, and N goes on '
          'from it', (tester) async {
        await open(tester);
        await press(tester, 'file-b.png');
        await answered(tester);
        expect(worded(tester, 'picture-said'), startsWith('After · '));
        await space(tester);
        expect(worded(tester, 'picture-said'), startsWith('Before · '));
        await space(tester);
        expect(worded(tester, 'picture-said'), startsWith('After · '));

        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await answered(tester);
        expect(said(tester, 'path'), 'c.dart');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await answered(tester);
        expect(said(tester, 'path'), 'b.png');
      });

      testWidgets('one that came by itself takes no keys, till it is pressed', (
        tester,
      ) async {
        await open(tester, spot: ChangesSpot.parse('?part=whole&file=b.png'));
        expect(said(tester, 'path'), 'b.png');
        final before = FocusManager.instance.primaryFocus;
        await space(tester);
        expect(worded(tester, 'picture-said'), startsWith('After · '));
        expect(FocusManager.instance.primaryFocus, before);

        await tester.tap(key('picture-shown'));
        await tester.pump();
        expect(worded(tester, 'picture-said'), startsWith('Before · '));
        await space(tester);
        expect(worded(tester, 'picture-said'), startsWith('After · '));
      });

      testWidgets('one moved with two fingers takes the keys', (tester) async {
        await open(tester, spot: ChangesSpot.parse('?part=whole&file=b.png'));
        await tester.drag(
          key('picture-shown'),
          const Offset(40, 0),
          kind: PointerDeviceKind.trackpad,
        );
        await tester.pump();
        expect(book.stand.place, isNotNull);
        expect(worded(tester, 'picture-said'), startsWith('After · '));
        await space(tester);
        expect(worded(tester, 'picture-said'), startsWith('Before · '));
        await tester.pumpAndSettle();
      });

      testWidgets('what the reader left stays as the panel folds, and is '
          'gone with the file', (tester) async {
        await open(tester);
        await press(tester, 'file-b.png');
        await answered(tester);
        await space(tester);
        book.stand.place = const PicturePlace(scale: 4, centre: Offset(10, 9));
        for (final beside in [false, true]) {
          listed.value = beside;
          await tester.pump();
          await answered(tester);
          expect(worded(tester, 'picture-said'), startsWith('Before · '));
          expect(book.stand.place!.scale, closeTo(4, 1e-6));
          expect(book.stand.place!.centre.dx, closeTo(10, 1e-6));
        }
        // The keys too.
        await space(tester);
        expect(worded(tester, 'picture-said'), startsWith('After · '));

        await press(tester, 'file-a.dart');
        await answered(tester);
        await press(tester, 'file-b.png');
        await answered(tester);
        expect(book.stand.place, isNull);
        expect(tester.takeException(), isNull);
      });
    });
  });

  testWidgets('with Shift the parts up to the one pressed are taken', (
    tester,
  ) async {
    await show(tester);
    await press(tester, 'part-1');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(tester, 'part-2');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(book.choice, const ChangesStretches(1, 2));
  });

  group('several parts together', () {
    // Each part has 'lib/a.dart', and their own counts come to +30 −1.
    setUp(() {
      helper.rows['1-3'] = [
        changedFile('design.md', status: 'added', added: 7)
          ..['document'] = true,
        changedFile('lib/a.dart', old: 'old', now: 'new', added: 5, removed: 2),
      ];
    });

    Future<void> take(WidgetTester tester) async {
      book.choose(const ChangesStretches(1, 1));
      await tester.pump(Duration.zero);
      book.chooseUpTo(2);
    }

    testWidgets('have one count, of what they changed in all', (tester) async {
      await show(tester);
      expect(key('together'), findsNothing);
      final reading = Completer<void>();
      await take(tester);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(said(tester, 'together'), 'Total of 2 stretches|2 · +12 −2');
      final row = tester.getRect(key('together'));
      expect(
        row.top,
        greaterThanOrEqualTo(tester.getRect(key('parts-rule')).bottom),
      );
      expect(row.bottom, lessThanOrEqualTo(tester.getRect(key('files')).top));

      // The count of the files before does not stand for those being read.
      helper.holding = reading.future;
      book.chooseUpTo(3);
      await tester.pump();
      expect(said(tester, 'together'), 'Total of 3 stretches');
      reading.complete();
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(said(tester, 'together'), startsWith('Total of 3 stretches|3 · '));

      await press(tester, 'part-2');
      expect(key('together'), findsNothing);
    });

    testWidgets('say so when nothing is changed in all', (tester) async {
      helper.rows['1-3'] = [];
      await show(tester);
      await take(tester);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(said(tester, 'together'), 'Total of 2 stretches|no edits');
    });
  });

  testWidgets('the arrows, N and P go through the edits of all the files', (
    tester,
  ) async {
    helper.rows['1-null'] = [
      changedFile('a', old: 'a1', now: 'a2'),
      changedFile('b', old: 'b1', now: 'b2'),
    ];
    helper.texts['a1'] = '1\n2\n3\n4\n5\n'.codeUnits;
    helper.texts['a2'] = '1\nx\n3\n4\ny\n'.codeUnits;
    await show(tester);
    String at() => tester.widget<Text>(key('at')).data!;
    expect(at(), 'edit 1 of 2');
    await press(tester, 'next');
    expect(at(), 'edit 2 of 2');
    await press(tester, 'next');
    expect(said(tester, 'path'), 'b');
    expect(book.canStep(forward: true), isFalse);

    await tester.tap(grid);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(said(tester, 'path'), 'a');
    expect(at(), 'edit 2 of 2');
    await tester.tap(grid);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(at(), 'edit 1 of 2');
  });

  // The finding 8 of the code's review.
  testWidgets('a tab come back to stands where it was read, not at the edit '
      'gone to last', (tester) async {
    helper.rows['1-null'] = [changedFile('a', old: 'a1', now: 'a2')];
    final lines = [for (var line = 0; line < 400; line++) 'line $line'];
    helper.texts['a1'] = '${lines.join('\n')}\n'.codeUnits;
    lines[100] = 'one';
    lines[300] = 'two';
    helper.texts['a2'] = '${lines.join('\n')}\n'.codeUnits;
    await show(tester);
    final view = tester.widget<MaterialApp>(find.byType(MaterialApp));

    Future<void> leaveAndReturn() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view);
      await tester.pump();
      await tester.pump(Duration.zero);
    }

    await press(tester, 'next');
    expect(mdGridDrawn(tester, grid), contains('two'));
    await leaveAndReturn();
    expect(mdGridDrawn(tester, grid), contains('two'));

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(grid),
        scrollDelta: const Offset(0, -2000),
      ),
    );
    await tester.pump();
    await tester.pump(Duration.zero);
    final read = mdGridDrawn(tester, grid);
    expect(read, isNot(contains('two')));
    expect(read, isNot(contains('one')));
    await leaveAndReturn();
    expect(mdGridDrawn(tester, grid), read);
  });

  group('with the panel folded', () {
    testWidgets('the head says the part, a long name of it cut and whole in '
        'its tooltip, and the file by its name first', (tester) async {
      listed.value = false;
      helper.rows['1-3'] = [
        changedFile(
          'lib/a/very/long/way/down/the/folders/of/it/all/deep/name.dart',
          old: 'old',
          now: 'new',
        ),
      ];
      await show(tester, size: const Size(480, 400));
      book.choose(const ChangesStretches(1, 2));
      await tester.pump();
      await tester.pump(Duration.zero);
      const both = 'Before the design review — After design review 1';
      expect(tester.widget<Text>(key('of-part')).data, both);
      expect(find.byTooltip(both), findsOneWidget);
      expect(
        tester.getSize(key('of-part')).width,
        lessThanOrEqualTo(480 * 0.4),
      );
      expect(said(tester, 'path'), startsWith('name.dart  lib/a/very'));
      expect(
        find.byTooltip(
          'lib/a/very/long/way/down/the/folders/of/it/all/deep/name.dart',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      // The list beside names the part itself.
      tester.view.physicalSize = const Size(900, 400);
      listed.value = true;
      await tester.pump();
      expect(key('of-part'), findsNothing);
    });

    testWidgets(
      'what keeps the changes from being read is said over the file',
      (tester) async {
        await show(tester);
        helper.failure = const HelperProtocolException('io', 'No disk');
        helper.moved();
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(key('trouble'), findsNothing);
        listed.value = false;
        await tester.pump();
        expect(said(tester, 'trouble'), 'The changes did not read: No disk');
        expect(grid, findsOneWidget);
      },
    );

    testWidgets('a part with no edits is named all the same', (tester) async {
      listed.value = false;
      helper.rows['1-null'] = [];
      await show(tester);
      expect(tester.widget<Text>(key('of-part')).data, 'The whole task');
      expect(find.text('No edits here.'), findsOneWidget);
    });

    testWidgets('the list comes back where it was read, and with the file '
        'open in sight if another is open', (tester) async {
      helper.rows['1-null'] = [
        for (var i = 10; i < 90; i++)
          changedFile('f$i.dart', old: 'old', now: 'new'),
      ];
      await show(tester);
      await tester.drag(key('files'), const Offset(0, -400));
      await tester.pump();
      ScrollPosition at() => tester
          .state<ScrollableState>(
            find.descendant(
              of: key('files'),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      final read = at().pixels;
      expect(read, greaterThan(100));
      Future<void> foldAndBack({VoidCallback? meanwhile}) async {
        listed.value = false;
        await tester.pump();
        meanwhile?.call();
        await tester.pump(Duration.zero);
        listed.value = true;
        await tester.pump();
        await tester.pump();
      }

      await foldAndBack();
      expect(at().pixels, read);
      await foldAndBack(
        meanwhile: () => book.open(
          book.files!.firstWhere((file) => file.path == 'f89.dart'),
        ),
      );
      expect(key('file-f89.dart').hitTestable(), findsOneWidget);
    });
  });

  testWidgets('N goes on from a press in the list, whatever '
      'had the keys', (tester) async {
    helper.rows['1-null'] = [
      changedFile('a', old: 'a1', now: 'a2'),
      changedFile('b', old: 'b1', now: 'b2'),
    ];
    helper.texts['a1'] = '1\n2\n3\n4\n5\n'.codeUnits;
    helper.texts['a2'] = '1\nx\n3\n4\ny\n'.codeUnits;
    await show(tester);
    await press(tester, 'file-a');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(tester.widget<Text>(key('at')).data, 'edit 2 of 2');
  });

  group('N goes on past a file with no lines, the keys in the text', () {
    Future<void> inText(WidgetTester tester) async {
      helper.rows['1-null'] = [
        changedFile('a', old: 'a1', now: 'a2'),
        changedFile('b.zip')..['binary'] = true,
        changedFile('c', old: 'c1', now: 'c2'),
      ];
      for (final name in ['a', 'c']) {
        helper.texts['${name}1'] = '1\n2\n3\n'.codeUnits;
        helper.texts['${name}2'] = '1\nx\n3\n'.codeUnits;
      }
      await show(tester);
      await tester.tapAt(tester.getTopLeft(grid) + const Offset(120, 12));
      await tester.pump(kDoubleTapTimeout);
      // The text itself has them, not the file's place.
      expect(book.list.keys.hasFocus, isTrue);
      expect(book.list.keys.hasPrimaryFocus, isFalse);
    }

    Future<void> next(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pump();
    }

    String? open() => book.shown?.file.path;

    testWidgets('opened in the list', (tester) async {
      await inText(tester);
      await press(tester, 'file-b.zip');
      expect(open(), 'b.zip');
      await next(tester);
      expect(open(), 'c');
    });

    testWidgets('come to by N', (tester) async {
      await inText(tester);
      await next(tester);
      expect(open(), 'b.zip');
      await next(tester);
      expect(open(), 'c');
    });

    testWidgets('and on in the text of another', (tester) async {
      await inText(tester);
      await press(tester, 'file-c');
      expect(open(), 'c');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(open(), 'b.zip');
    });
  });

  group('says why there is nothing', () {
    Future<void> says(WidgetTester tester, String text) async {
      await show(tester);
      expect(tester.widget<Text>(key('said').first).data, text);
    }

    testWidgets('no session took the task', (tester) async {
      helper.summary = {...helper.summary, 'stretches': [], 'total': null};
      await says(tester, 'No session has taken this task yet.');
    });

    testWidgets('its snapshots were not kept', (tester) async {
      helper.summary = {
        ...helper.summary,
        'stretches': [],
        'total': null,
        'lost': true,
      };
      await says(
        tester,
        "Snapshots of this task's work were not kept: there is nothing to "
        'show its edits by.',
      );
    });

    testWidgets('begun before this version', (tester) async {
      helper.summary = {
        ...helper.summary,
        'stretches': [],
        'total': null,
        'old': true,
      };
      await says(
        tester,
        'The task was begun before this version, and there is nothing left to '
        'put its changes together from.',
      );
    });

    testWidgets('a helper that does not know of it, with nothing to press', (
      tester,
    ) async {
      helper.failure = const HelperProtocolException('unknown_request', 'no');
      await says(
        tester,
        'The helper is older than the app and keeps no changes of tasks. '
        'Register it again in Settings → Helper service.',
      );
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('a refusal, asked again by a press', (tester) async {
      helper.failure = const HelperProtocolException('io', 'No disk');
      await says(tester, 'The changes did not read: No disk');
      helper.failure = null;
      await tester.tap(find.text('Read again'));
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(key('part-whole'), findsOneWidget);
    });

    testWidgets('a part with no edits', (tester) async {
      helper.rows['1-null'] = [];
      await says(tester, 'No edits here.');
    });

    testWidgets('a file that is no text', (tester) async {
      helper.rows['1-null'] = [changedFile('a.zip')..['binary'] = true];
      await says(tester, 'Not a text file: there are no lines to compare.');
    });
  });

  group('picture', () {
    goldensNeedUTC();
    for (final brightness in Brightness.values) {
      testWidgets('of the tab, ${brightness.name}', (tester) async {
        helper.rows['1-null'] = [
          changedFile('docs/design.md', status: 'added')..['document'] = true,
          changedFile('lib/panel/view.dart', old: 'v1', now: 'v2', removed: 1)
            ..['mixed'] = true,
          changedFile('lib/panel/new.dart', status: 'added', added: 12),
          changedFile('lib/gone.dart', status: 'deleted', added: 0, removed: 9),
        ];
        helper.texts['v1'] = '# Title\none\ntwo\nthree\n'.codeUnits;
        helper.texts['v2'] = '# Title\none\nTWO\nthree\nfour\n'.codeUnits;
        await show(
          tester,
          size: const Size(1100, 360),
          brightness: brightness,
          locale: const Locale('ru'),
          spot: ChangesSpot.parse('?part=whole&file=lib%2Fpanel%2Fview.dart'),
        );
        await expectLater(
          find.byType(ChangesBeside),
          matchesGoldenFile('../goldens/task-changes-${brightness.name}.png'),
        );
      }, tags: 'macos');
    }
  });
}
