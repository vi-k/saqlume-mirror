import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_picture_boxes.dart';
import 'package:saqlume/markdown/md_pictures.dart';
import 'package:saqlume/markdown/md_view.dart';
import 'package:saqlume/project/watched_file.dart';

import '../support/real_io.dart';
import 'md_grid_helpers.dart';
import 'md_picture_files.dart';

/// Task 517: a markdown file's pictures on its page.
void main() {
  late Directory room;
  late String dir;
  late List<String> tabbed;
  late List<Uri> opened;
  late ConsoleLinks links;
  late WatchedFiles files;
  final grid = find.byType(MdGridView);

  setUp(() {
    MdPictureBook.forget();
    room = Directory.systemTemp.createTempSync('saqlume-md-pictures-view');
    dir = room.path;
    tabbed = [];
    opened = [];
    links =
        ConsoleLinks(
            opener: _Opener(opened),
            home: dir,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..tab = (path, {line, at, from}) {
            tabbed.add(path);
            return true;
          };
    files = WatchedFiles();
    addTearDown(files.dispose);
  });
  tearDown(() => room.deleteSync(recursive: true));

  File write(String name, List<int> bytes) =>
      File('$dir/$name')..writeAsBytesSync(bytes);

  /// `a.md` holding [text] on its page, in a window of [size].
  Future<void> show(
    WidgetTester tester,
    String text, {
    Size size = const Size(600, 400),
    MdLook look = MdLook.text,
    int? place,
    int placeLines = 0,
    void Function(int place, int lines)? onPlace,
  }) async {
    final path = '$dir/a.md';
    final file = File(path);
    if (!file.existsSync() || file.readAsStringSync() != text) {
      file.writeAsStringSync(text);
    }
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final document = files.hold(path);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: MarkdownView(
            path: path,
            document: document,
            links: links,
            look: look,
            place: place,
            placeLines: placeLines,
            onPlace: onPlace,
          ),
        ),
      ),
    );
    await settleIo(tester, () => document.state == WatchedFileState.ready);
    await tester.pump();
  }

  Finder picture([String? caption]) => caption == null
      ? find.byWidgetPredicate((w) => w is Image || w is SvgPicture)
      : find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == caption,
          ),
          matching: find.byWidgetPredicate(
            (w) => w is Image || w is SvgPicture,
          ),
        );

  Future<void> shown(WidgetTester tester, [int count = 1]) async {
    await settleIo(tester, () => picture().evaluate().length >= count);
    await tester.pump();
  }

  RenderMdGrid render(WidgetTester tester) => mdGridUnder(tester, grid);
  List<String> drawn(WidgetTester tester) => mdGridDrawn(tester, grid);

  /// The number of the drawn line that holds [words].
  int lineOf(WidgetTester tester, String words) =>
      drawn(tester).indexWhere((line) => line.contains(words));

  ScrollPosition scroll(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: grid, matching: find.byType(Scrollable)).first,
      )
      .position;

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
  void viewTest(String description, Future<void> Function(WidgetTester) body) =>
      testWidgets(description, variant: macOS, body);

  group('the place of pictures', () {
    const cell = Size(10, 20);
    MdPictureFile file(
      double width,
      double height, {
      double scale = 1,
      String kind = 'png',
    }) => MdPictureFile(
      path: '/$width-$height.$kind',
      modified: DateTime(2026),
      length: 1,
      size: Size(width, height),
      scale: scale,
    );
    MdPictureBoxes of(
      List<MdPictureFile?> files, {
      double width = 300,
      double height = 400,
      double ratio = 1,
    }) => MdPictureBoxes.of(
      files,
      width: width,
      height: height,
      cell: cell,
      ratio: ratio,
    );

    test('one at its own size, on whole lines with room about it', () {
      final boxes = of([file(50, 30)]);
      expect(boxes.places, [const Rect.fromLTWH(0, 5, 50, 30)]);
      expect(boxes.rows, 2);
      expect(of([file(50, 31)]).rows, 3);
    });

    test('one of no density is a pixel a pixel, a Retina one as it was', () {
      Size on(double ratio, MdPictureFile file) {
        final size = of([file], ratio: ratio).places.single!.size;
        // Of a third of a point the last digit is lost.
        double read(double value) => (value * 1000).roundToDouble() / 1000;
        return Size(read(size.width), read(size.height));
      }

      expect(on(1, file(120, 60)), const Size(120, 60));
      expect(on(1.5, file(120, 60)), const Size(80, 40));
      expect(on(2, file(120, 60)), const Size(60, 30));
      for (final ratio in [1.0, 1.5, 2.0]) {
        expect(on(ratio, file(120, 60, scale: 2)), const Size(120, 60));
        expect(on(ratio, file(120, 60, kind: 'svg')), const Size(120, 60));
      }
      // Still no wider than the text.
      expect(on(2, file(1200, 60)), const Size(300, 15));
    });

    test('those of a row stand on whole pixels', () {
      final boxes = MdPictureBoxes.of(
        [file(33, 20), file(33, 20)],
        width: 300,
        height: 400,
        cell: const Size(7.83, 20),
        ratio: 2,
      );
      expect(boxes.places.last!.left * 2 % 1, 0);
    });

    test('a wide one as wide as the text, a tall one seen whole', () {
      expect(of([file(600, 100)]).places.single!.size, const Size(300, 50));
      expect(of([file(100, 1600)]).places.single!.size, const Size(20, 320));
      // A view of three lines still has a picture of two.
      expect(
        of([file(100, 400)], height: 60).places.single!.size,
        const Size(10, 40),
      );
      expect(of([file(5000, 1)]).places.single!.size, const Size(300, 1));
    });

    test('several side by side while they fit, then under them', () {
      final boxes = of([
        file(100, 30),
        null,
        file(100, 50),
        file(100, 10),
        file(80, 10),
      ]);
      expect(boxes.places, [
        const Rect.fromLTWH(0, 5, 100, 30),
        null,
        const Rect.fromLTWH(110, 5, 100, 50),
        const Rect.fromLTWH(0, 65, 100, 10),
        const Rect.fromLTWH(110, 65, 80, 10),
      ]);
      expect(boxes.rows, 4);
      expect(boxes.hit(const Offset(115, 50)), 2);
      expect(boxes.hit(const Offset(105, 20)), isNull);
      expect(boxes.hit(const Offset(20, 50)), isNull);
    });
  });

  viewTest('a picture stands on its line, its caption under it', (
    tester,
  ) async {
    write('a.png', pngOf(100, 50));
    await show(tester, 'before\n\nwords\n![cap](a.png)\nafter\n\n- ![](a.png)');
    expect(drawn(tester).take(5), ['before', '', 'words', 'cap', 'after']);
    await shown(tester, 2);
    final cell = render(tester).cellSize;
    final rows = lineOf(tester, 'cap') - lineOf(tester, 'words') - 1;
    expect(rows, ((50 + 2 * (cell.height / 4).round()) / cell.height).ceil());
    final at = tester.getRect(picture('cap'));
    expect(at.size, const Size(100, 50));
    expect(
      at.topLeft - tester.getTopLeft(grid),
      Offset(RenderMdGrid.inset, 3 * cell.height + (cell.height / 4).round()),
    );
    // One with no caption has nothing under it, and stands past its marker.
    expect(drawn(tester).where((line) => line.contains('a.png')), isEmpty);
    expect(
      tester.getRect(picture().last).left - tester.getRect(picture('cap')).left,
      closeTo(2 * cell.width, 0.01),
    );
  });

  viewTest('a picture is as large as the tab it opens in has it', (
    tester,
  ) async {
    write('a.png', pngOf(100, 60));
    write('shot.png', pngOf(100, 60, dpi: 144));
    await show(tester, '![a](a.png)\n\n![shot](shot.png)');
    await shown(tester, 2);
    expect(tester.getSize(picture('a')), const Size(100, 60));
    expect(tester.getSize(picture('shot')), const Size(50, 30));
    // The window goes to a Retina screen, as large in points.
    tester.view
      ..physicalSize = const Size(1200, 800)
      ..devicePixelRatio = 2;
    await tester.pumpAndSettle();
    expect(tester.getSize(picture('a')), const Size(50, 30));
    expect(tester.getSize(picture('shot')), const Size(50, 30));
  });

  viewTest('a picture at its own size is sharp wherever it stands', (
    tester,
  ) async {
    write('a.png', pngOf(40, 40, colour: 0xFFFFFF, checked: true));
    final after = [for (var i = 0; i < 40; i++) 'line $i'].join('\n\n');
    await show(tester, '- item\n- ![](a.png)\n\n$after');
    tester.view
      ..physicalSize = const Size(1200, 800)
      ..devicePixelRatio = 2;
    await shown(tester, 1);
    await settleIo(
      tester,
      () => tester.widget<RawImage>(find.byType(RawImage)).image != null,
    );
    // Between two pixels of the screen, as a trackpad leaves the text.
    scroll(tester).jumpTo(7.3);
    await tester.pumpAndSettle();
    final at = tester.getRect(picture());
    expect(tester.getSize(picture()), const Size(20, 20));
    var boundary = tester.renderObject(grid);
    while (!boundary.isRepaintBoundary) {
      boundary = boundary.parent!;
    }
    // The layer is the screen's picture of it, for a test alone.
    // ignore: invalid_use_of_protected_member
    final layer = boundary.layer! as OffsetLayer;
    final pixels = await tester.runAsync(() async {
      final image = await layer.toImage(boundary.paintBounds, pixelRatio: 2);
      final bytes = await image.toByteData();
      return [
        for (var y = 2; y < 36; y++)
          for (var x = 2; x < 36; x++)
            bytes!.getUint8(
              4 *
                  (((at.top * 2).round() + y) * image.width +
                      (at.left * 2).round() +
                      x),
            ),
      ];
    });
    expect(pixels!.toSet(), {0, 255});
  });

  viewTest('a picture follows the window and the view', (tester) async {
    write('wide.png', pngOf(500, 100));
    write('tall.png', pngOf(50, 1000));
    const text = '![w](wide.png)\n\n![t](tall.png)';
    await show(tester, text);
    await shown(tester, 2);
    expect(tester.getSize(picture('w')), const Size(500, 100));
    final cell = render(tester).cellSize;
    expect(
      tester.getSize(picture('t')).height,
      closeTo(400 - 4 * cell.height, 0.01),
    );
    tester.view.physicalSize = const Size(300, 300);
    await tester.pumpAndSettle();
    final columns = ((300 - 2 * RenderMdGrid.inset) / cell.width).floor();
    expect(
      tester.getSize(picture('w')).width,
      closeTo(columns * cell.width, 0.01),
    );
    expect(
      tester.getSize(picture('t')).height,
      closeTo(300 - 4 * cell.height, 0.01),
    );
  });

  viewTest('a file come, written over and gone is on the page so', (
    tester,
  ) async {
    await show(tester, '![cap](a.png)\n\n![s](s.svg)');
    expect(drawn(tester).first, 'cap');
    final file = write('a.png', pngOf(20, 30));
    await shown(tester);
    file.writeAsBytesSync(pngOf(40, 60));
    await settleIo(
      tester,
      () => tester.getSize(picture('cap')) == const Size(40, 60),
    );
    file.deleteSync();
    await settleIo(tester, () => picture().evaluate().isEmpty);
    expect(drawn(tester).first, 'cap');
    write(
      's.svg',
      '<svg xmlns="http://www.w3.org/2000/svg" width="30" height="12"/>'
          .codeUnits,
    );
    await shown(tester);
    expect(tester.getSize(find.byType(SvgPicture)), const Size(30, 12));
  });

  viewTest('one that does not decode is its caption', (tester) async {
    final whole = pngOf(200, 200);
    // Its head says its size, its body is spoiled.
    write('a.png', [...whole]..fillRange(45, whole.length - 20, 0xAA));
    await show(tester, '![cap](a.png)\n\nend');
    var tried = false;
    await settleIo(tester, () {
      final now = picture().evaluate().isNotEmpty;
      tried = tried || now;
      return tried && !now;
    });
    expect(drawn(tester).first, 'cap');
    write('a.png', whole);
    await shown(tester);
    await tester.pumpAndSettle();
    expect(picture(), findsOneWidget);
  });

  viewTest('what is read above leaves the line at the top', (tester) async {
    final text = [
      '![one](a.png)',
      for (var i = 0; i < 80; i++) 'line $i',
      '![two](b.png)',
      for (var i = 80; i < 160; i++) 'line $i',
    ].join('\n\n');
    await show(tester, text);
    scroll(tester).jumpTo(render(tester).cellSize.height * 100);
    await tester.pump();
    final top = drawn(tester).first;
    final before = scroll(tester).pixels;
    write('a.png', pngOf(100, 200));
    await settleIo(tester, () => scroll(tester).pixels != before);
    expect(drawn(tester).first, top);
  });

  viewTest('the pictures near the view alone are drawn', (tester) async {
    for (var i = 0; i < 40; i++) {
      write('p$i.png', pngOf(60, 60 + i));
    }
    await show(
      tester,
      [for (var i = 0; i < 40; i++) '![cap $i](p$i.png)'].join('\n\n'),
    );
    await shown(tester);
    await settleIo(
      tester,
      () => render(tester).mdLayout!.pictureRows.length == 40,
    );
    await tester.pumpAndSettle();
    final some = picture().evaluate().length;
    expect(some, inInclusiveRange(4, 16));
    expect(picture('cap 0'), findsOneWidget);
    expect(picture('cap 39'), findsNothing);
    scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    expect(picture('cap 0'), findsNothing);
    expect(picture('cap 39'), findsOneWidget);
    // Every one in sight stands over its caption.
    final cell = render(tester).cellSize.height;
    for (final (index, line) in drawn(tester).indexed) {
      if (!line.startsWith('cap ')) continue;
      final at = tester.getRect(picture(line.trimRight()));
      final top = index * cell - scroll(tester).pixels % cell;
      expect(at.bottom - tester.getTopLeft(grid).dy, lessThanOrEqualTo(top));
      expect(at.bottom - tester.getTopLeft(grid).dy, greaterThan(top - cell));
    }
  });

  viewTest('a GIF moves only in sight', (tester) async {
    File('test/changes/fixtures/moves.gif').copySync('$dir/m.gif');
    await show(
      tester,
      [
        for (var i = 0; i < 24; i++) 'line $i',
        '![cap](m.gif)',
        for (var i = 0; i < 60; i++) 'tail $i',
      ].join('\n\n'),
    );
    await shown(tester);
    bool moves() => TickerMode.valuesOf(tester.element(picture('cap'))).enabled;
    expect(moves(), isFalse);
    final cell = render(tester).cellSize.height;
    scroll(tester).jumpTo(40 * cell);
    await tester.pump();
    await tester.pump();
    expect(moves(), isTrue);
    scroll(tester).jumpTo(20 * cell);
    await tester.pump();
    await tester.pump();
    expect(moves(), isFalse);
  });

  group('presses', () {
    Future<void> tap(
      WidgetTester tester,
      Offset at, {
      bool command = false,
      int buttons = kPrimaryButton,
    }) async {
      if (command) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse, buttons: buttons);
      if (command) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 500));
    }

    viewTest('a press opens it, with Command where its link leads', (
      tester,
    ) async {
      write('a.png', pngOf(100, 60));
      write('b.png', pngOf(100, 60));
      await show(
        tester,
        'words\n\n[![ci](a.png)](https://ci.dev/) ![b](b.png)',
      );
      await shown(tester, 2);
      final ci = tester.getCenter(picture('ci'));
      await tap(tester, ci);
      expect(tabbed, ['$dir/a.png']);
      expect(opened, isEmpty);
      await tap(tester, ci, command: true);
      expect(opened, [Uri.parse('https://ci.dev/')]);
      await tap(tester, tester.getCenter(picture('b')), command: true);
      expect(tabbed, ['$dir/a.png', '$dir/b.png']);
      // Beside them it is the text's press.
      await tap(
        tester,
        tester.getRect(picture('b')).centerRight + const Offset(20, 0),
      );
      expect(tabbed, hasLength(2));
    });

    viewTest('in the source each address opens its own', (tester) async {
      write('a.png', pngOf(100, 60));
      write('b.png', pngOf(100, 60));
      const text =
          '[![one](a.png) ![two](b.png)](https://x.dev/)\n\n'
          '[see ![it](a.png)](https://y.dev/)';
      await show(
        tester,
        text,
        size: const Size(1200, 400),
        look: MdLook.source,
      );
      final cell = render(tester).cellSize;
      Future<void> press(String line, String address) async {
        final row = lineOf(tester, line);
        final column = drawn(tester)[row].indexOf(address);
        await tap(
          tester,
          tester.getTopLeft(grid) +
              Offset(
                render(tester).left + (column + 1.5) * cell.width,
                (row + 0.5) * cell.height,
              ),
          command: true,
        );
      }

      await press('one', 'b.png');
      expect(tabbed, ['$dir/b.png']);
      await press('one', 'a.png');
      await press('see', 'a.png');
      expect(tabbed, ['$dir/b.png', '$dir/a.png', '$dir/a.png']);
      expect(opened, isEmpty);
      await press('one', 'https');
      await press('see', 'https');
      expect(opened, [
        Uri.parse('https://x.dev/'),
        Uri.parse('https://y.dev/'),
      ]);
    });

    viewTest("a chosen cell's copy is what it shows, by a label too", (
      tester,
    ) async {
      await show(
        tester,
        '| head |\n|---|\n| ![cap][p] and [link][p] |\n\n[p]: x.png',
      );
      final cell = render(tester).cellSize;
      final row = lineOf(tester, 'cap and link');
      final at =
          tester.getTopLeft(grid) +
          Offset(
            RenderMdGrid.inset + 4.5 * cell.width,
            (row + 0.5) * cell.height,
          );
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 500));
      final copied = await _copied(tester);
      expect(copied, contains('cap and link'));
      expect(copied, isNot(contains('[p]')));
    });

    viewTest('the right button has the menu of the file', (tester) async {
      write('a.png', pngOf(100, 60));
      await show(tester, '![cap](a.png)');
      await shown(tester);
      await tap(
        tester,
        tester.getCenter(picture('cap')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      final onPicture = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(MenuItemButton),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .toList();
      expect(onPicture, isNotEmpty);
      expect(tabbed, isEmpty);
    });

    viewTest('a drag from it selects nothing, one across it its words', (
      tester,
    ) async {
      write('a.png', pngOf(100, 60));
      await show(tester, 'above\n\n![cap](a.png)\n\nbelow');
      await shown(tester);
      final state = tester.state<MdGridViewState>(grid);
      final cell = render(tester).cellSize;
      final corner = tester.getTopLeft(grid) + const Offset(9, 0);
      final below =
          corner +
          Offset(3 * cell.width, (lineOf(tester, 'below') + 0.5) * cell.height);
      Future<void> drag(Offset from, Offset to) async {
        final mouse = await tester.startGesture(
          from,
          kind: PointerDeviceKind.mouse,
        );
        await mouse.moveTo(Offset.lerp(from, to, 0.5)!);
        await mouse.moveTo(to);
        await mouse.up();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await drag(tester.getCenter(picture('cap')), below);
      expect(state.selectedLines, isNull);
      expect(tabbed, isEmpty);
      await drag(corner + Offset(0, cell.height / 2), below);
      final copied = await _copied(tester);
      expect(copied, 'above\n\ncap\n\nbel');
    });

    viewTest('the wheel and the trackpad over it scroll the text', (
      tester,
    ) async {
      write('a.png', pngOf(100, 200));
      await show(
        tester,
        ['![cap](a.png)', for (var i = 0; i < 60; i++) 'line $i'].join('\n\n'),
      );
      await shown(tester);
      final at = tester.getCenter(picture('cap'));
      final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 30)));
      await tester.pumpAndSettle();
      expect(scroll(tester).pixels, 30);
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(at);
      await pad.panZoomUpdate(at, pan: const Offset(0, -40));
      await pad.panZoomEnd();
      await tester.pumpAndSettle();
      expect(scroll(tester).pixels, greaterThan(40));
    });

    viewTest('the pointer over it is a hand', (tester) async {
      write('a.png', pngOf(100, 60));
      await show(tester, '![cap](a.png)');
      await shown(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(picture('cap')));
      await tester.pumpAndSettle();
      MouseCursor? cursor() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
      expect(cursor(), SystemMouseCursors.click);
      await mouse.moveTo(
        tester.getRect(picture('cap')).centerRight + const Offset(30, 0),
      );
      await tester.pumpAndSettle();
      expect(cursor(), isNot(SystemMouseCursors.click));
    });
  });

  viewTest('a file left in the middle of a tall picture opens there', (
    tester,
  ) async {
    write('a.png', pngOf(100, 300));
    final text = [
      for (var i = 0; i < 20; i++) 'line $i',
      '![](a.png)',
      '![](a.png)',
      for (var i = 20; i < 60; i++) 'line $i',
    ].join('\n\n');
    (int, int)? left;
    await show(tester, text, onPlace: (place, lines) => left = (place, lines));
    await shown(tester, 2);
    final cell = render(tester).cellSize.height;
    scroll(tester).jumpTo(45 * cell);
    await tester.pump();
    final top = tester.getTopLeft(picture().first).dy;
    expect(top, lessThan(0));
    expect(left!.$2, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await show(tester, text, place: left!.$1, placeLines: left!.$2);
    await tester.pump();
    expect(scroll(tester).pixels, 45 * cell);
    expect(tester.getTopLeft(picture().first).dy, top);
  });

  viewTest('a picture under the top grown smaller leaves the top on it', (
    tester,
  ) async {
    final file = write('a.png', pngOf(100, 300));
    await show(
      tester,
      [
        for (var i = 0; i < 20; i++) 'line $i',
        '![](a.png)',
        for (var i = 20; i < 60; i++) 'line $i',
      ].join('\n\n'),
    );
    await shown(tester);
    final cell = render(tester).cellSize.height;
    // Twelve lines into it.
    scroll(tester).jumpTo(52 * cell);
    await tester.pump();
    file.writeAsBytesSync(pngOf(100, 60));
    await settleIo(
      tester,
      () => tester.getSize(picture()) == const Size(100, 60),
    );
    final at = tester.getRect(picture());
    expect(at.top, lessThan(0));
    expect(at.bottom, inInclusiveRange(0, cell));
    // And gone, its name is there.
    file.deleteSync();
    await settleIo(tester, () => picture().evaluate().isEmpty);
    expect(drawn(tester).first, 'a.png');
  });

  viewTest('the source look has none, and the page keeps its place', (
    tester,
  ) async {
    write('a.png', pngOf(100, 300));
    final text = [
      for (var i = 0; i < 20; i++) 'line $i',
      '![cap](a.png)',
      for (var i = 20; i < 60; i++) 'line $i',
    ].join('\n\n');
    await show(tester, text);
    await shown(tester);
    final cell = render(tester).cellSize.height;
    scroll(tester).jumpTo(45 * cell);
    await tester.pump();
    await show(tester, text, look: MdLook.source);
    await tester.pumpAndSettle();
    expect(picture(), findsNothing);
    expect(drawn(tester).first, contains('![cap](a.png)'));
    await show(tester, text);
    await tester.pumpAndSettle();
    expect(picture('cap'), findsOneWidget);
    expect(tester.getTopLeft(picture('cap')).dy, inInclusiveRange(0, cell));
  });
}

/// What Command-C copies.
Future<String?> _copied(WidgetTester tester) async {
  String? copied;
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
  messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  return copied;
}

final class _Opener implements LinkOpener {
  _Opener(this.opened);

  final List<Uri> opened;

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async => true;
}
