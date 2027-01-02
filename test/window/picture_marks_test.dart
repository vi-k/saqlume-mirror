import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/marks/mark_mode.dart';
import 'package:saqlume/marks/mark_note.dart';
import 'package:saqlume/marks/marked_picture.dart';
import 'package:saqlume/marks/marked_words.dart';
import 'package:saqlume/marks/picture_marks.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/window/image_file_view.dart';

import '../support/mark_fixtures.dart';

// The owner's task 647, 2027-01-02: remarks on the places of a mock-up that
// is a picture.
void main() {
  group('a frame', () {
    const size = Size(200, 100);
    Rect? drawn(Offset from, Offset to, {double scale = 1}) =>
        frameDrawn(from, to, size: size, scale: scale);

    test('is what was drawn, either way, cut at the edge', () {
      const frame = Rect.fromLTRB(20, 30, 60, 50);
      expect(drawn(const Offset(20, 30), const Offset(60, 50)), frame);
      expect(drawn(const Offset(60, 50), const Offset(20, 30)), frame);
      expect(
        drawn(const Offset(150, 50), const Offset(900, 900)),
        const Rect.fromLTRB(150, 50, 200, 100),
      );
    });

    test('begun past the edge is none', () {
      expect(drawn(const Offset(-1, 50), const Offset(60, 60)), isNull);
      expect(drawn(const Offset(50, 101), const Offset(60, 60)), isNull);
    });

    test('of a press is a small one around it, as large on the screen '
        'however the picture is zoomed', () {
      const at = Offset(100, 50);
      expect(drawn(at, at)!.size, const Size(44, 44));
      expect(drawn(at, at, scale: 8)!.size, const Size(5.5, 5.5));
      // Three points of the screen are a press still, four are a frame.
      expect(drawn(at, at + const Offset(3, 0))!.width, 44);
      expect(drawn(at, at + const Offset(0.5, 0), scale: 8)!.width, 1);
      expect(
        drawn(Offset.zero, Offset.zero),
        const Rect.fromLTRB(0, 0, 22, 22),
      );
    });

    test('of a straight line is no line', () {
      expect(
        drawn(const Offset(20, 50), const Offset(80, 50)),
        const Rect.fromLTRB(20, 46, 80, 54),
      );
    });
  });

  group('the field stands', () {
    Offset at(Rect spot, [Size view = const Size(600, 400)]) =>
        MarkNotePlace(() => spot)
            .getPositionForChild(view, const Size(222, 80));

    test('at the right of the place, under it with no room', () {
      expect(at(const Rect.fromLTWH(50, 60, 40, 40)), const Offset(100, 60));
      // Not at its left, over what stands in the same row.
      expect(at(const Rect.fromLTWH(540, 60, 40, 40)), const Offset(372, 110));
    });

    test('at the left of a tall one, with no room under it or over it', () {
      expect(at(const Rect.fromLTWH(400, 10, 190, 380)), const Offset(168, 10));
    });

    test('under a wide one, and over it with no room there', () {
      expect(at(const Rect.fromLTWH(100, 60, 450, 40)), const Offset(100, 110));
      expect(
        at(const Rect.fromLTWH(100, 300, 450, 90)),
        const Offset(100, 210),
      );
    });

    test('never past the edge, the place out of sight or not', () {
      const view = Size(600, 400);
      for (final spot in const [
        Rect.fromLTWH(0, 0, 600, 400),
        Rect.fromLTWH(-900, -900, 40, 40),
        Rect.fromLTWH(900, 900, 40, 40),
        Rect.fromLTWH(50, 390, 40, 40),
      ]) {
        final field = at(spot) & const Size(222, 80);
        expect((Offset.zero & view).expandToInclude(field), Offset.zero & view);
      }
    });
  });

  test('a mode goes with its tab and goes as it closes', () {
    final modes = MarkModes();
    final mode = modes.of('row', '/old/a.png')..toggle();
    modes.move('row', '/old/a.png', '/new/a.png');
    expect(modes.of('row', '/new/a.png'), same(mode));
    expect(modes.of('row', '/old/a.png').on, isFalse);
    expect(modes.of('other', '/new/a.png').on, isFalse);
    modes.keep((key, path) => key == 'row' && path == '/new/a.png');
    expect(modes.of('row', '/new/a.png'), same(mode));
    modes.keep((_, _) => false);
    expect(modes.of('row', '/new/a.png').on, isFalse);
  });

  group('over a picture', () {
    late Directory room;
    late String path;
    late _Watcher watcher;
    late MarkMode mode;
    late FakeMarkPlace place;
    late List<String> went;

    setUp(() {
      room = Directory.systemTemp.createTempSync('picture-marks');
      path = '${room.path}/b.png';
      watcher = _Watcher();
      mode = MarkMode();
      place = FakeMarkPlace();
      went = [];
    });
    tearDown(() {
      watcher.close();
      room.deleteSync(recursive: true);
    });

    ImageFileViewState view(WidgetTester tester) =>
        tester.state(find.byType(ImageFileView));
    final note = find.byKey(const ValueKey('mark-note'));
    final field = find.byKey(const ValueKey('mark-note-field'));
    final picture = find.byKey(const ValueKey('image-file-picture'));
    String said(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('mark-note-goes'))).data!;
    String written(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;
    List<int> numbers(WidgetTester tester) => [
      for (final paint in tester.widgetList<CustomPaint>(
        find.ancestor(of: picture, matching: find.byType(CustomPaint)),
      ))
        if (paint.foregroundPainter case PictureMarksPainter(:final marks))
          for (final mark in marks) mark.number,
    ];

    Future<void> read(WidgetTester tester) async {
      while (view(tester).readsEnded < view(tester).readsBegun ||
          view(tester).readsBegun < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    /// The picture, 400 by 200, in a view of 400 by 300 over its line:
    /// at its own size, in the middle.
    Future<void> show(WidgetTester tester, {bool on = true}) async {
      tester.view
        ..physicalSize = const Size(600, 400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (on) mode.toggle();
      await tester.runAsync(() async {
        for (final name in ['a', 'b', 'c']) {
          File('${room.path}/$name.png')
              .writeAsBytesSync(await pictureOf(400, 200));
        }
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: ImageFileView(
                path: path,
                watcher: watcher,
                settle: Duration.zero,
                onStep: went.add,
                onClose: () => went.add('closed'),
                mode: mode,
                marks: place,
              ),
            ),
          ),
        );
        await read(tester);
      });
      await tester.pump();
      await tester.pump();
    }

    Offset on(WidgetTester tester, double x, double y) =>
        tester.getTopLeft(picture) + Offset(x, y);

    /// The mouse draws a frame on the picture's points.
    Future<void> draw(WidgetTester tester, Offset from, Offset to) async {
      final mouse = await tester.startGesture(
        on(tester, from.dx, from.dy),
        kind: PointerDeviceKind.mouse,
      );
      final end = on(tester, to.dx, to.dy);
      await mouse.moveTo(on(tester, from.dx + 20, from.dy + 20));
      await mouse.moveTo(end);
      await tester.pump();
      await mouse.up();
      await tester.pump();
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    testWidgets('drawn by the mouse, the words go with the place in its own '
        'pixels, and the keys come back', (tester) async {
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      expect(view(tester).scale, 1);
      expect(note, findsOneWidget);
      expect(said(tester), 'To the prompt · Enter adds it');
      await tester.enterText(field, '  bigger ');
      await press(tester, LogicalKeyboardKey.enter);

      final remark = place.given.single;
      expect(remark.rect, const Rect.fromLTRB(40, 20, 140, 60));
      expect(remark.words, 'bigger');
      expect((remark.source, remark.kind, remark.page), (path, 'png', false));
      expect(remark.bytes, File(path).readAsBytesSync());
      expect(note, findsNothing);
      expect(mode.on, isTrue);
      // The next place begins with an empty field, and Esc is the view's.
      await draw(tester, const Offset(10, 10), const Offset(60, 60));
      expect(written(tester), isEmpty);
    });

    testWidgets('a mouse moves the picture with the mode off alone', (
      tester,
    ) async {
      await show(tester, on: false);
      final was = tester.getTopLeft(picture);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      expect(tester.getTopLeft(picture), isNot(was));
      expect(note, findsNothing);
      await tester.pumpAndSettle();

      mode.toggle();
      await tester.pump();
      final now = tester.getTopLeft(picture);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      expect(tester.getTopLeft(picture), now);
      expect(note, findsOneWidget);
    });

    testWidgets('two fingers and the wheel move and zoom it in the mode too', (
      tester,
    ) async {
      await show(tester);
      final was = tester.getTopLeft(picture);
      final fingers = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      final at = on(tester, 200, 100);
      await fingers.panZoomStart(at);
      await fingers.panZoomUpdate(at, pan: const Offset(30, 20));
      await fingers.panZoomUpdate(at, pan: const Offset(60, 40));
      await tester.pump();
      await fingers.panZoomEnd();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(picture), isNot(was));
      expect(note, findsNothing);

      final before = view(tester).scale;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: on(tester, 200, 100),
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pumpAndSettle();
      expect(view(tester).scale, greaterThan(before));
    });

    testWidgets('the place is the picture\'s however it is zoomed', (
      tester,
    ) async {
      for (final zoom in [0.25, 8.0]) {
        mode = MarkMode();
        place = FakeMarkPlace();
        await tester.pumpWidget(const SizedBox());
        await show(tester);
        final viewer = tester.widget<InteractiveViewer>(
          find.byType(InteractiveViewer),
        );
        final middle = tester.getCenter(find.byType(InteractiveViewer));
        viewer.transformationController!.value = Matrix4.identity()
          ..translateByDouble(middle.dx, middle.dy, 0, 1)
          ..scaleByDouble(zoom, zoom, zoom, 1)
          ..translateByDouble(-middle.dx, -middle.dy, 0, 1);
        await tester.pump();
        final mouse = await tester.startGesture(
          middle,
          kind: PointerDeviceKind.mouse,
        );
        await mouse.moveBy(const Offset(20, 10));
        await mouse.up();
        await tester.pump();
        await tester.enterText(field, 'here');
        await press(tester, LogicalKeyboardKey.enter);
        final rect = place.given.single.rect;
        expect(rect.width, moreOrLessEquals(20 / zoom, epsilon: 0.01));
        expect(rect.height, moreOrLessEquals(10 / zoom, epsilon: 0.01));
        // The view's middle is the picture's, but for the line under it.
        expect(rect.left, moreOrLessEquals(200, epsilon: 0.01));
      }
    });

    testWidgets('a press past the picture chooses nothing', (tester) async {
      await show(tester);
      await draw(tester, const Offset(-20, 20), const Offset(60, 60));
      expect(note, findsNothing);
      // Nor does it take the keys of the field open.
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'big');
      await draw(tester, const Offset(-20, 20), const Offset(60, 60));
      await press(tester, LogicalKeyboardKey.enter);
      expect(place.given.single.words, 'big');
    });

    testWidgets('Esc closes one at a time: the field, the mode, the tab', (
      tester,
    ) async {
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'not done');
      await press(tester, LogicalKeyboardKey.escape);
      expect(note, findsNothing);
      expect(mode.on, isTrue);

      // What was written waits for the next place.
      await draw(tester, const Offset(200, 20), const Offset(240, 60));
      expect(written(tester), 'not done');
      await press(tester, LogicalKeyboardKey.escape);

      // Held, it goes no further than one.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(mode.on, isFalse);
      expect(went, isEmpty);
      await press(tester, LogicalKeyboardKey.escape);
      expect(went, ['closed']);
    });

    testWidgets('another place takes the words written', (tester) async {
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'this');
      await draw(tester, const Offset(10, 150), const Offset(50, 190));
      expect(written(tester), 'this');
      await press(tester, LogicalKeyboardKey.enter);
      expect(place.given.single.rect, const Rect.fromLTRB(10, 150, 50, 190));
    });

    testWidgets('the keys of the field are its own, but those that zoom', (
      tester,
    ) async {
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      // Nothing written is nothing added.
      await press(tester, LogicalKeyboardKey.enter);
      expect(place.given, isEmpty);
      expect(note, findsOneWidget);
      await tester.enterText(field, 'one');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(went, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(tester, LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(written(tester), 'one\n');
      expect(place.given, isEmpty);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await press(tester, LogicalKeyboardKey.equal);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(view(tester).scale, greaterThan(1));
      // Out of the field they are the picture's again.
      await press(tester, LogicalKeyboardKey.escape);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(went, ['${room.path}/c.png']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('an input method\'s Enter and Esc are its own', (tester) async {
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'x');
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'xni',
          selection: TextSelection.collapsed(offset: 3),
          composing: TextRange(start: 1, end: 3),
        ),
      );
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.escape);
      expect(place.given, isEmpty);
      expect(note, findsOneWidget);
    });

    testWidgets("the key of a quote turns it on and off, in the field too", (
      tester,
    ) async {
      await show(tester, on: false);
      Future<void> quote() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(
          LogicalKeyboardKey.quoteSingle,
          physicalKey: PhysicalKeyboardKey.quote,
        );
        await tester.pump();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      }

      await quote();
      expect(mode.on, isTrue);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'kept');
      await quote();
      expect(mode.on, isFalse);
      expect(note, findsNothing);
      expect(mode.words.text, 'kept');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(went, ['${room.path}/a.png']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a place that takes none says why and holds the words', (
      tester,
    ) async {
      final words = lookupAppLocalizations(const Locale('en'));
      place.refused = MarkRefusal.command;
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      expect(said(tester), words.markCommandThere);
      await tester.enterText(field, 'bigger');
      await press(tester, LogicalKeyboardKey.enter);
      expect(place.given, isEmpty);
      expect(written(tester), 'bigger');

      // It changes its mind, and the field hears it.
      place.refuse(null);
      await tester.pump();
      expect(said(tester), 'To the prompt · Enter adds it');

      // Refused as it was put in, until written again or tried again.
      place.fails = MarkRefusal.unwritten;
      await press(tester, LogicalKeyboardKey.enter);
      expect(said(tester), words.markUnwritten);
      expect(written(tester), 'bigger');
      place.fails = null;
      await press(tester, LogicalKeyboardKey.enter);
      expect(place.given, hasLength(2));
      expect(note, findsNothing);
    });

    testWidgets('while its frame is drawn a second Enter adds no second', (
      tester,
    ) async {
      final drawing = place.holds = Completer<void>();
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'once');
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.enter);
      await draw(tester, const Offset(200, 20), const Offset(240, 60));
      expect(place.given, hasLength(1));
      drawing.complete();
      await tester.pump();
      await tester.pump();
      expect(note, findsNothing);
      expect(mode.words.text, isEmpty);
    });

    testWidgets('the picture written anew keeps the remark being written, and '
        'the frames of the old one are not on it', (tester) async {
      await show(tester, on: false);
      final stamp = '${sha256.convert(File(path).readAsBytesSync())}';
      MarkedPicture marked(String source, String stamp, int number) =>
          MarkedPicture(
            source: source,
            stamp: stamp,
            clean: '/clean/$number.png',
            width: 400,
            height: 200,
            marks: [
              PlaceMark(
                number: number,
                label: 'Frame $number',
                rect: const Rect.fromLTWH(10, 10, 20, 20),
              ),
            ],
          );
      place.show([
        marked(path, stamp, 1),
        marked(path, 'older', 2),
        marked('${room.path}/a.png', stamp, 3),
      ]);
      await tester.pump();
      // With the mode off too.
      expect(numbers(tester), [1]);

      mode.toggle();
      await tester.pump();
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'bigger');
      final ended = view(tester).readsEnded;
      await tester.runAsync(() async {
        File(path).writeAsBytesSync(await pictureOf(800, 400));
        watcher.tell(path);
        while (view(tester).readsEnded == ended) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      });
      await tester.pump();
      expect(numbers(tester), isEmpty);
      await press(tester, LogicalKeyboardKey.enter);
      expect(place.given.single.rect, const Rect.fromLTRB(80, 40, 280, 120));
      expect(place.given.single.words, 'bigger');
    });

    testWidgets('left for another tab, what was written is there again', (
      tester,
    ) async {
      await show(tester);
      await draw(tester, const Offset(40, 20), const Offset(140, 60));
      await tester.enterText(field, 'later');
      await tester.pumpWidget(const SizedBox());
      await show(tester, on: false);
      expect(written(tester), 'later');
      await press(tester, LogicalKeyboardKey.enter);
      expect(place.given.single.words, 'later');
    });
  });
}

/// Tells the view of changes when the test says so.
final class _Watcher extends FolderWatcher {
  final _changes = StreamController<FolderEvent>.broadcast();

  @override
  Stream<FolderEvent> watch(String folder, {bool recursive = false}) =>
      _changes.stream;

  @override
  Future<void> ready(String folder, {bool recursive = false}) => Future.value();

  void tell(String path) => _changes.add((path: path, destination: null));

  void close() => unawaited(_changes.close());
}
