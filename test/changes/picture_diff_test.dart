import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/changes/picture_diff.dart';

/// Points [width] by [height], each as [colour] says, opaque white where it
/// says nothing.
PicturePoints points(
  int width,
  int height, [
  int? Function(int x, int y)? colour,
]) {
  final bytes = Uint8List(width * height * 4);
  final data = ByteData.sublistView(bytes);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      data.setUint32((y * width + x) * 4, colour?.call(x, y) ?? 0xFFFFFFFF);
    }
  }
  return (bytes: bytes, width: width, height: height);
}

const black = 0x000000FF, clear = 0x00000000;

int? Function(int, int) box(int left, int top, int width, int height, int of) =>
    (x, y) => x >= left && x < left + width && y >= top && y < top + height
    ? of
    : null;

void main() {
  test('the same points are the same picture', () {
    final diff = PictureDiff.of(points(30, 20), points(30, 20));
    expect(diff.likeness, PictureLikeness.same);
    expect(diff.boxes, isEmpty);
  });

  test('a place of another colour is boxed, by whole squares', () {
    final diff = PictureDiff.of(
      points(200, 100),
      points(200, 100, box(42, 18, 10, 10, black)),
    );
    expect(diff.likeness, PictureLikeness.changed);
    expect(diff.boxes, [(left: 40, top: 16, right: 56, bottom: 32)]);
  });

  test('two places apart are two boxes, two close by one', () {
    PictureDiff two(int x) => PictureDiff.of(
      points(200, 100),
      points(
        200,
        100,
        (px, py) =>
            box(0, 0, 8, 8, black)(px, py) ?? box(x, 0, 8, 8, black)(px, py),
      ),
    );
    expect(two(24).boxes, [(left: 0, top: 0, right: 32, bottom: 8)]);
    expect(two(32).boxes, hasLength(2));
  });

  test('a line moved within a square is a change', () {
    final diff = PictureDiff.of(
      points(24, 24, (x, y) => x == 9 && y >= 8 && y < 16 ? black : clear),
      points(24, 24, (x, y) => x == 14 && y >= 8 && y < 16 ? black : clear),
    );
    expect(diff.likeness, PictureLikeness.changed);
    expect(diff.boxes, [(left: 8, top: 8, right: 16, bottom: 16)]);
  });

  test('what became clear is a change', () {
    final diff = PictureDiff.of(
      points(64, 64, (_, _) => black),
      points(64, 64, (x, y) => box(16, 16, 8, 8, clear)(x, y) ?? black),
    );
    expect(diff.boxes, [(left: 16, top: 16, right: 24, bottom: 24)]);
  });

  group('a picture of another size', () {
    test('taller has the strip below', () {
      final diff = PictureDiff.of(points(100, 50), points(100, 70));
      expect(diff.likeness, PictureLikeness.changed);
      expect(diff.boxes, [(left: 0, top: 50, right: 100, bottom: 70)]);
    });

    test('narrower has the strip it lost', () {
      final diff = PictureDiff.of(points(100, 50), points(80, 50));
      expect(diff.boxes, [(left: 80, top: 0, right: 100, bottom: 50)]);
    });

    test('grown both ways has two, not one of all of it', () {
      final diff = PictureDiff.of(points(800, 800), points(808, 808));
      expect(diff.boxes, [
        (left: 800, top: 0, right: 808, bottom: 808),
        (left: 0, top: 800, right: 800, bottom: 808),
      ]);
    });

    test('wider and lower has what each had alone', () {
      final diff = PictureDiff.of(points(100, 60), points(120, 40));
      expect(diff.boxes, [
        (left: 100, top: 0, right: 120, bottom: 40),
        (left: 0, top: 40, right: 100, bottom: 60),
      ]);
    });
  });

  test('a little all over is weak, and boxed nowhere', () {
    final diff = PictureDiff.of(
      points(400, 400, (_, _) => 0x808080FF),
      points(400, 400, (x, y) => (x + y).isEven ? 0x848484FF : 0x7C7C7CFF),
    );
    expect(diff.likeness, PictureLikeness.weak);
    expect(diff.boxes, isEmpty);
  });

  test('a point or two are found, however pale', () {
    final diff = PictureDiff.of(
      points(400, 400),
      points(400, 400, box(200, 80, 2, 1, 0xF8F8F8FF)),
    );
    expect(diff.likeness, PictureLikeness.changed);
    expect(diff.boxes, [(left: 200, top: 80, right: 208, bottom: 88)]);
  });

  test('a ring is boxed along itself', () {
    final diff = PictureDiff.of(
      points(800, 800),
      points(
        800,
        800,
        (x, y) => math.min(math.min(x, y), math.min(799 - x, 799 - y)) < 8
            ? black
            : null,
      ),
    );
    final area = diff.boxes.fold(
      0,
      (sum, box) => sum + (box.right - box.left) * (box.bottom - box.top),
    );
    expect(area, lessThan(800 * 800 ~/ 5));
  });

  test('each square that differs is in a box, and no box is mostly clear', () {
    final random = math.Random(457);
    for (var round = 0; round < 60; round++) {
      final width = 1 + random.nextInt(400), height = 1 + random.nextInt(400);
      final edits = [
        for (var i = random.nextInt(9); i >= 0; i--)
          box(
            random.nextInt(width),
            random.nextInt(height),
            1 + random.nextInt(60),
            1 + random.nextInt(60),
            black,
          ),
      ];
      int? edited(int x, int y) {
        for (final edit in edits) {
          if (edit(x, y) case final colour?) return colour;
        }
        return null;
      }

      final diff = PictureDiff.of(
        points(width, height),
        points(width, height, edited),
      );
      bool boxed(int x, int y) => diff.boxes.any(
        (box) =>
            x >= box.left && x < box.right && y >= box.top && y < box.bottom,
      );
      // By squares: how many of their points were edited.
      final squares = <(int, int), int>{};
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          if (edited(x, y) == null) continue;
          squares.update((x ~/ 8, y ~/ 8), (n) => n + 1, ifAbsent: () => 1);
        }
      }
      final marked = {
        for (final MapEntry(:key, :value) in squares.entries)
          if (value >= 2) key,
      };
      for (final (column, row) in marked) {
        expect(boxed(column * 8, row * 8), isTrue, reason: 'round $round');
      }
      for (final box in diff.boxes) {
        final columns = (box.right - box.left + 7) ~/ 8;
        final rows = (box.bottom - box.top + 7) ~/ 8;
        final within = marked.where(
          (at) =>
              at.$1 * 8 >= box.left &&
              at.$1 * 8 < box.right &&
              at.$2 * 8 >= box.top &&
              at.$2 * 8 < box.bottom,
        );
        expect(
          within.length * 4 >= columns * rows || math.max(columns, rows) <= 8,
          isTrue,
          reason: 'round $round, $box',
        );
      }
    }
  });

  group('away from the window', () {
    Future<PicturePoints> read(String name) async {
      final codec = await ui.instantiateImageCodec(
        File('test/changes/fixtures/$name').readAsBytesSync(),
      );
      final image = (await codec.getNextFrame()).image;
      final data = (await image.toByteData())!;
      return (
        bytes: data.buffer.asUint8List(),
        width: image.width,
        height: image.height,
      );
    }

    test('it says the same', () async {
      final (old, now) = (
        points(200, 100),
        points(210, 100, box(42, 18, 10, 10, black)),
      );
      final here = PictureDiff.of(old, now);
      final away = await pictureDiffAway(old, now);
      expect(away.likeness, here.likeness);
      expect(away.boxes, here.boxes);
    });

    test('a JPEG of a window saved again is weak', () async {
      final diff = await pictureDiffAway(
        await read('saved-90.jpg'),
        await read('saved-75.jpg'),
      );
      expect(diff.likeness, PictureLikeness.weak);
    });
  });
}
