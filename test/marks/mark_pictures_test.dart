import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/marks/mark_painter.dart';
import 'package:saqlume/marks/mark_pictures.dart';
import 'package:saqlume/marks/marked_picture.dart';

const blue = ui.Color(0xFF2040C0);

/// A picture of one colour, or of [noise], which a PNG makes no smaller.
Future<Uint8List> pictureOf(int width, int height, {bool noise = false}) async {
  final ui.Image image;
  if (noise) {
    final random = math.Random(1);
    final pixels = Uint8List.fromList([
      for (var i = 0; i < width * height; i++) ...[
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
        255,
      ],
    ]);
    final decoded = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      decoded.complete,
    );
    image = await decoded.future;
  } else {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(blue, ui.BlendMode.src);
    image = await recorder.endRecording().toImage(width, height);
  }
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// A drawn file's size and the colour of any of its pixels.
Future<({int width, int height, ui.Color Function(double, double) at})> read(
  String path,
) async {
  final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  final image = (await codec.getNextFrame()).image;
  final bytes = (await image.toByteData())!;
  final width = image.width;
  return (
    width: width,
    height: image.height,
    at: (double x, double y) {
      final at = (y.floor() * width + x.floor()) * 4;
      return ui.Color.fromARGB(
        bytes.getUint8(at + 3),
        bytes.getUint8(at),
        bytes.getUint8(at + 1),
        bytes.getUint8(at + 2),
      );
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory room;
  late MarkPictures pictures;
  setUp(() {
    room = Directory.systemTemp.createTempSync('saqlume-marks-');
    pictures = MarkPictures('${room.path}/place-marks');
  });
  tearDown(() => room.deleteSync(recursive: true));
  String pastes() => '${room.path}/paste';

  Future<MarkedPicture> marked(
    Uint8List bytes,
    List<(int, ui.Rect)> marks, {
    MarkPictures? of,
  }) async {
    final kept = (await (of ?? pictures).keep(bytes, kind: 'png'))!;
    return MarkedPicture(
      source: '/work/login.png',
      stamp: 'a',
      clean: kept.path,
      width: kept.width,
      height: kept.height,
      marks: [
        for (final (number, rect) in marks)
          PlaceMark(number: number, label: 'Frame $number', rect: rect),
      ],
    );
  }

  MarkedPicture drawnOf(MarksDrawn drawn) => (drawn as MarksOnPicture).picture;

  for (final (width, height) in [(64, 64), (1170, 2532), (1200, 9000)]) {
    test('draws a frame and its number on $width×$height', () async {
      final rect = ui.Rect.fromLTWH(
        width * 0.5,
        height * 0.5,
        width * 0.3,
        height * 0.35,
      );
      final picture = await marked(await pictureOf(width, height), [(1, rect)]);
      final drawn = drawnOf(
        await pictures.draw(picture, 'Frame 1\nhere', into: pastes()),
      );
      expect(drawn.shows, [1]);
      expect(drawn.drawn, startsWith('${pastes()}/'));
      final image = await read(drawn.drawn!);
      final scale = math.min(1, MarkPictures.longest / height);
      expect(image.width, (width * scale).round());
      expect(image.height, math.min(height, MarkPictures.longest));
      ui.Color at(ui.Offset point) =>
          image.at(point.dx * scale, point.dy * scale);
      expect(at(rect.bottomCenter), markColour);
      expect(at(rect.centerRight), markColour);
      expect(at(rect.center), blue, reason: 'what is marked stays seen');
      expect(at(rect.bottomRight * 1.15), blue);
      // The number's ground, beside the digits.
      final unit = markUnit(ui.Size(width * 1.0, height * 1.0));
      expect(
        at(rect.topLeft + ui.Offset(unit * 0.2, -unit * 0.64)),
        markColour,
      );
    });
  }

  test('a number is 22 pixels tall as an agent sees it, and no more than a '
      'third of a small picture', () {
    expect(markUnit(const ui.Size(800, 600)), 22);
    expect(markUnit(const ui.Size(3136, 900)), 44);
    expect(markUnit(const ui.Size(40, 400)), 14);
  });

  test('a number stays on the picture', () {
    const size = ui.Size(200, 100);
    for (final rect in const [
      ui.Rect.fromLTWH(0, 0, 200, 100),
      ui.Rect.fromLTWH(195, 95, 5, 5),
      ui.Rect.fromLTWH(60, 50, 20, 20),
    ]) {
      final box = markNumberBox(rect, 30, size: size, unit: 20);
      expect(box.left, greaterThan(0));
      expect(box.top, greaterThan(0));
      expect(box.right, lessThan(size.width));
      expect(box.bottom, lessThan(size.height));
    }
    expect(
      markNumberBox(
        const ui.Rect.fromLTWH(60, 50, 20, 20),
        5,
        size: size,
        unit: 20,
      ).topLeft,
      const ui.Offset(54, 36),
    );
  });

  test('numbers of frames begun in one corner stand side by side', () {
    const size = ui.Size(200, 100);
    List<ui.Rect> boxes(List<ui.Rect> rects) {
      final taken = <ui.Rect>[];
      for (final rect in rects) {
        taken.add(markNumberBox(rect, 5, size: size, unit: 20, taken: taken));
      }
      return taken;
    }

    // The whole of a screen and its header; then one past the right edge.
    for (final rects in const [
      [
        ui.Rect.fromLTWH(1, 2, 198, 96),
        ui.Rect.fromLTWH(4, 6, 100, 20),
        ui.Rect.fromLTWH(1, 2, 50, 50),
      ],
      [ui.Rect.fromLTWH(190, 2, 9, 9), ui.Rect.fromLTWH(190, 2, 9, 50)],
    ]) {
      final all = boxes(rects);
      for (final (index, box) in all.indexed) {
        expect((ui.Offset.zero & size).intersect(box), box);
        for (final other in all.skip(index + 1)) {
          expect(box.overlaps(other), isFalse, reason: '$box $other');
        }
      }
    }
    // No room for any more: one over another, and it ends.
    expect(boxes(List.filled(60, ui.Rect.zero)), hasLength(60));
  });

  test('draws the frames whose line is there, each time a new file', () async {
    const first = ui.Rect.fromLTWH(20, 60, 60, 40);
    const second = ui.Rect.fromLTWH(200, 160, 60, 40);
    final picture = await marked(await pictureOf(300, 300), [
      (1, first),
      (2, second),
    ]);
    final both = drawnOf(
      await pictures.draw(picture, 'Frame 1\na\n\nFrame 2\nb', into: pastes()),
    );
    expect(both.shows, [1, 2]);
    final one = drawnOf(
      await pictures.draw(both, 'Frame 2\nb', into: pastes()),
    );
    expect(one.shows, [2]);
    expect(one.drawn, isNot(both.drawn));
    final image = await read(one.drawn!);
    expect(image.at(first.center.dx, first.bottom), blue);
    expect(image.at(second.center.dx, second.bottom), markColour);
    expect(one.marks, picture.marks, reason: 'the first comes back');

    final none = drawnOf(await pictures.draw(one, 'words', into: pastes()));
    expect(none.drawn, isNull);
    expect(none.shows, isEmpty);
    expect(
      Directory(pastes()).listSync().map((file) => file.path),
      everyElement(endsWith('.png')),
      reason: 'no half-written file',
    );
  });

  test('makes a picture too large for a field smaller, and refuses one '
      'still too large', () async {
    final bytes = await pictureOf(256, 256, noise: true);
    const mark = (1, ui.Rect.fromLTWH(100, 100, 80, 80));
    // A quarter of the pixels at each step.
    final half = MarkPictures('${room.path}/half', largest: 100000);
    final drawn = drawnOf(
      await half.draw(
        await marked(bytes, [mark], of: half),
        'Frame 1',
        into: pastes(),
      ),
    );
    final image = await read(drawn.drawn!);
    expect((image.width, image.height), (128, 128));
    expect(image.at(70, 90), markColour, reason: 'the frame as much smaller');

    final tiny = MarkPictures('${room.path}/tiny', largest: 100);
    expect(
      await tiny.draw(
        await marked(bytes, [mark], of: tiny),
        'Frame 1',
        into: pastes(),
      ),
      isA<MarksTooLarge>(),
    );
  });

  test('says what it could not read or write', () async {
    expect(
      await pictures.keep(Uint8List.fromList([1, 2, 3]), kind: 'png'),
      isNull,
    );
    final picture = await marked(await pictureOf(50, 50), [
      (1, const ui.Rect.fromLTWH(10, 10, 20, 20)),
    ]);
    File('${room.path}/file').writeAsStringSync('');
    expect(
      await pictures.draw(picture, 'Frame 1', into: '${room.path}/file'),
      isA<MarksUnwritten>(),
    );
    File(picture.clean).deleteSync();
    expect(
      await pictures.draw(picture, 'Frame 1', into: pastes()),
      isA<MarksUnwritten>(),
    );
  });

  test('sweeps the clean copies that are old and in no draft', () async {
    final bytes = await pictureOf(10, 10);
    final now = DateTime.utc(2027, 1, 10);
    Future<String> copy(Duration old) async {
      final path = (await pictures.keep(bytes, kind: 'png'))!.path;
      File(path).setLastModifiedSync(now.subtract(old));
      return path;
    }

    final fresh = await copy(const Duration(hours: 23));
    final drafted = await copy(const Duration(days: 9));
    final left = await copy(const Duration(hours: 25));
    pictures.sweep({drafted}, const Duration(days: 1), now: now);
    expect([fresh, drafted, left].map((path) => File(path).existsSync()), [
      true,
      true,
      false,
    ]);
  });
}
