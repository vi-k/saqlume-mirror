import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/shared/smaller_image.dart';

/// Task 597: a picture made smaller as its file is read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory room;
  setUp(() {
    room = Directory.systemTemp.createTempSync('saqlume-smaller');
  });
  tearDown(() {
    imageCache.clear();
    room.deleteSync(recursive: true);
  });

  /// White strokes one pixel wide on black, one in every [every].
  Future<File> strokes(int width, int height, {required int every}) async {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(const Color(0xFF000000), .src);
    for (var x = every ~/ 2; x < width; x += every) {
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), 0, 1, height.toDouble()),
        Paint()..color = const Color(0xFFFFFFFF),
      );
    }
    final drawn = await recorder.endRecording().toImage(width, height);
    final png = await drawn.toByteData(format: ImageByteFormat.png);
    return File('${room.path}/a.png')
      ..writeAsBytesSync(png!.buffer.asUint8List());
  }

  Future<Image> shown(ImageProvider provider) {
    final shown = Completer<Image>();
    provider
        .resolve(ImageConfiguration.empty)
        .addListener(
          ImageStreamListener(
            (info, _) => shown.complete(info.image),
            onError: shown.completeError,
          ),
        );
    return shown.future;
  }

  /// The red of the middle line of [image], but for its ends.
  Future<List<int>> line(Image image) async {
    final pixels = (await image.toByteData())!;
    return [
      for (var x = 1; x < image.width - 1; x++)
        pixels.getUint8(4 * (image.height ~/ 2 * image.width + x)),
    ];
  }

  for (final times in [3, 4, 6, 8]) {
    test('a picture made $times times smaller keeps its strokes', () async {
      final file = await strokes(64 * times, 64, every: times);
      final image = await shown(
        SmallerFileImage(file, smaller: (width: 64, height: 64 ~/ times)),
      );
      expect((image.width, image.height), (64, 64 ~/ times));
      expect(await line(image), everyElement(closeTo(255 / times, 24)));
    });
  }

  // Blending four points drops none exactly twice smaller, and a stroke in
  // eight a little off that: a whole of an odd size, or a second step of
  // almost two (the review of task 597).
  for (final (from, to) in [
    (3073, 1024),
    (3074, 1024),
    (4094, 1024),
    (3800, 1024),
    (2561, 1024),
    (2046, 1024),
    (1946, 1024),
    (1537, 1024),
    (1300, 1024),
  ]) {
    test('each stroke is kept from $from pixels across to $to', () async {
      // Seventeen apart: they fall on the pixels every way there is.
      final file = await strokes(from, 64, every: 17);
      final image = await shown(
        SmallerFileImage(
          file,
          smaller: (width: to, height: (64 * to / from).ceil()),
        ),
      );
      final lit = await line(image);
      final times = from / to;
      final kept = [
        for (var x = 8 + 17; x < from - 17; x += 17)
          () {
            final at = ((x + 0.5) / times).floor() - 1;
            var sum = 0;
            for (var i = at - 2; i <= at + 2; i++) {
              sum += lit[i];
            }
            return sum * times / 255;
          }(),
      ];
      // Its share of the light, were each point counted alike: 1.
      expect(kept, everyElement(inInclusiveRange(0.45, 1.6)));
    });
  }

  test('one that is no larger stays as it is', () async {
    final file = await strokes(40, 20, every: 8);
    final image = await shown(
      SmallerFileImage(file, smaller: (width: 64, height: 32)),
    );
    expect((image.width, image.height), (40, 20));
    final whole = await shown(SmallerFileImage(file));
    expect((whole.width, whole.height), (40, 20));
  });

  // A field may hold sixty screenshots of 17 MB at once.
  test('the decoder halves what halves evenly, and no other', () async {
    Future<(int?, int?)> decodedAt(PixelSize whole, PixelSize smaller) async {
      final file = await strokes(8, 8, every: 8);
      final asked = Completer<(int?, int?)>();
      final provider = SmallerFileImage(file, smaller: smaller);
      provider
          .loadImage(provider, (buffer, {getTargetSize}) {
            final to = getTargetSize!(whole.width, whole.height);
            asked.complete((to.width, to.height));
            return instantiateImageCodecWithSize(buffer);
          })
          .addListener(ImageStreamListener((_, _) {}));
      return asked.future;
    }

    const even = (width: 400, height: 100);
    expect(await decodedAt(even, (width: 500, height: 125)), (400, 100));
    expect(await decodedAt(even, (width: 300, height: 75)), (300, 75));
    expect(await decodedAt(even, (width: 220, height: 55)), (400, 100));
    expect(await decodedAt(even, (width: 200, height: 50)), (200, 50));
    expect(await decodedAt(even, (width: 40, height: 10)), (200, 50));
    const odd = (width: 401, height: 100);
    expect(await decodedAt(odd, (width: 300, height: 75)), (300, 75));
    expect(await decodedAt(odd, (width: 40, height: 10)), (401, 100));
  });

  test('two of one file at one size are one in the cache', () {
    final file = File('${room.path}/a.png');
    SmallerFileImage at(int width, {double scale = 1}) => SmallerFileImage(
      file,
      scale: scale,
      smaller: (width: width, height: 10),
    );
    expect(at(20), at(20));
    expect(at(20).hashCode, at(20).hashCode);
    expect(at(20), isNot(at(21)));
    expect(at(20), isNot(at(20, scale: 2)));
    expect(at(20), isNot(FileImage(file)));
    expect(FileImage(file), isNot(at(20)));
  });
}
