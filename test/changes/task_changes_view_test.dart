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
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/golden_clock.dart';
import '../support/task_changes_fakes.dart';

void main() {
  late FakeChanges helper;
  late List<ChangesSpot> spots;
  late TaskChangesBook book;
  late ValueNotifier<double> sideWidth;
  late int sideEnds;
  late ValueNotifier<PictureView> pictureView;
  final grid = find.byType(MdGridView);
  Finder key(String name) => find.byKey(ValueKey('changes-$name'));

  setUp(() {
    helper = FakeChanges();
    spots = [];
    sideWidth = ValueNotifier(320);
    sideEnds = 0;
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
          home: TaskChangesView(
            book: book,
            links: ConsoleLinks(
              opener: const _NoOpener(),
              home: '/Users/ann',
              hostNames: const {},
              note: (_) {},
              beep: () {},
            ),
            stageName: (stage) => stage == 'trial' ? 'Trial' : stage,
            onSpot: spots.add,
            side: sideWidth,
            onSide: (width) => sideWidth.value = width,
            onSideEnd: () => sideEnds++,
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

  testWidgets("the part after the owner's comments is named by them", (
    tester,
  ) async {
    helper.summary = summaryJson(boundaries: 6);
    await show(tester);
    expect(said(tester, 'part-6'), startsWith('After the comments · '));
  });

  for (final (name, size) in const [
    ('wide', Size(1000, 600)),
    ('folded', Size(500, 600)),
  ]) {
    testWidgets('what the helper knew is shown with a mark that the answer is '
        'on its way, which moves nothing as it goes: $name', (tester) async {
      helper
        ..kept = summaryJson()
        ..working = Completer();
      await show(tester, size: size);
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
    expect(said(tester, 'path'), isEmpty);
    expect(tester.widget<Text>(key('path')).data, 'lib/a.dart');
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
    final added = tester.widget<Text>(key('path')).style!.color;
    expect(
      added,
      tester.widget<Text>(key('sign-task:design.md').first).style!.color,
    );
    await press(tester, 'file-lib/a.dart');
    expect(over('M'), findsOneWidget);
    expect(tester.widget<Text>(key('path')).style!.color, isNot(added));
  });

  testWidgets('the edge of the list of files is dragged, and leaves the file '
      'its room', (tester) async {
    await show(tester);
    double side() => tester.getSize(key('side')).width;
    Future<void> drag(double by) async {
      await tester.dragFrom(
        tester.getCenter(key('divider')),
        Offset(by, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
    }

    expect(side(), 320);
    await drag(100);
    expect(side(), 420);
    expect(sideEnds, 1);
    await drag(-150);
    expect(side(), 270);
    await drag(900);
    expect(side(), 640);
    expect(sideWidth.value, 640);

    // Narrower, the tab gives way; as wide as before, the side is back.
    tester.view.physicalSize = const Size(800, 600);
    await tester.pump();
    expect(side(), 440);
    tester.view.physicalSize = const Size(1000, 600);
    await tester.pump();
    expect(side(), 640);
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
      await open(tester, old: bytes, now: bytes, size: const Size(440, 500));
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
        expect(worded(tester, 'path'), 'c.dart');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await answered(tester);
        expect(worded(tester, 'path'), 'b.png');
      });

      testWidgets('one that came by itself takes no keys, till it is pressed', (
        tester,
      ) async {
        await open(tester, spot: ChangesSpot.parse('?part=whole&file=b.png'));
        expect(worded(tester, 'path'), 'b.png');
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

      testWidgets('what the reader left stays where the tab folds, and is '
          'gone with the file', (tester) async {
        await open(tester);
        await press(tester, 'file-b.png');
        await answered(tester);
        await space(tester);
        book.stand.place = const PicturePlace(scale: 4, centre: Offset(10, 9));
        for (final width in [600.0, 1000.0]) {
          tester.view.physicalSize = Size(width, 600);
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

    testWidgets('have it in the menu of a narrow place', (tester) async {
      await show(tester, size: const Size(500, 600));
      await take(tester);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(
        said(tester, 'parts-menu'),
        'Before the design review — After design review 1|2 · +12 −2',
      );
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
    expect(tester.widget<Text>(key('path')).data, 'b');
    expect(book.canStep(forward: true), isFalse);

    await tester.tap(grid);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(tester.widget<Text>(key('path')).data, 'a');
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

  testWidgets('in a narrow place the parts and the files are two menus over '
      'the file', (tester) async {
    await show(tester, size: const Size(500, 600));
    expect(key('side'), findsNothing);
    expect(said(tester, 'parts-menu'), 'The whole task');
    expect(said(tester, 'files-menu'), 'design.md|3');
    await tester.tap(key('parts-menu'));
    await tester.pumpAndSettle();
    await press(tester, 'part-2');
    await tester.pumpAndSettle();
    expect(key('parts'), findsNothing);
    expect(said(tester, 'parts-menu'), 'After design review 1');
    await tester.tap(key('files-menu'));
    await tester.pumpAndSettle();
    await press(tester, 'file-lib/b.dart');
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(key('path')).data, 'lib/b.dart');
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
          size: const Size(900, 360),
          brightness: brightness,
          locale: const Locale('ru'),
          spot: ChangesSpot.parse('?part=whole&file=lib%2Fpanel%2Fview.dart'),
        );
        await expectLater(
          find.byType(TaskChangesView),
          matchesGoldenFile('../goldens/task-changes-${brightness.name}.png'),
        );
      }, tags: 'macos');
    }
  });
}

final class _NoOpener implements LinkOpener {
  const _NoOpener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
