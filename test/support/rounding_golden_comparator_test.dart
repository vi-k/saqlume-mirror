import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'rounding_golden_comparator.dart';

void main() {
  const side = 100;

  Future<Uint8List> png(void Function(Uint8List rgba) paint) async {
    final rgba = Uint8List(side * side * 4);
    for (var i = 0; i < rgba.length; i += 4) {
      rgba
        ..[i] = 120
        ..[i + 1] = 80
        ..[i + 2] = 40
        ..[i + 3] = 255;
    }
    paint(rgba);
    final decoded = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      side,
      side,
      ui.PixelFormat.rgba8888,
      decoded.complete,
    );
    final image = await decoded.future;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  void shift(Uint8List rgba, {required int pixels, required int by}) {
    for (var p = 0; p < pixels; p++) {
      rgba[p * 4] += by;
    }
  }

  final comparator = RoundingGoldenComparator(Uri.parse('/tmp/x_test.dart'));

  testWidgets('a sprinkle of pixels a few steps apart is the same picture', (
    tester,
  ) async {
    final same = await tester.runAsync(() async {
      final golden = await png((_) {});
      final runner = await png((rgba) => shift(rgba, pixels: 10, by: 11));
      return comparator.withinRounding(runner, golden);
    });
    expect(same, isTrue);
  });

  testWidgets('a colour moved further is a change', (tester) async {
    final same = await tester.runAsync(() async {
      final golden = await png((_) {});
      final changed = await png((rgba) => shift(rgba, pixels: 1, by: 40));
      return comparator.withinRounding(changed, golden);
    });
    expect(same, isFalse);
  });

  testWidgets('a slight tint over an area is a change', (tester) async {
    final same = await tester.runAsync(() async {
      final golden = await png((_) {});
      final tinted = await png((rgba) => shift(rgba, pixels: 500, by: 1));
      return comparator.withinRounding(tinted, golden);
    });
    expect(same, isFalse);
  });

  group('off macOS', () {
    final elsewhere = RoundingGoldenComparator(
      Uri.parse('/tmp/x_test.dart'),
      onMacOS: false,
    );
    final tagIt = isA<FlutterError>().having(
      (e) => e.message,
      'message',
      allOf(contains('drawn on macOS'), contains("'macos'")),
    );

    testWidgets('a comparison asks for the macos tag, not for pixels', (
      tester,
    ) async {
      final bytes = await tester.runAsync(() => png((_) {}));
      await expectLater(
        elsewhere.compare(bytes!, Uri.parse('x.png')),
        throwsA(tagIt),
      );
    });

    testWidgets('an update asks for it too and writes nothing', (tester) async {
      final dir = Directory.systemTemp.createTempSync('golden_off_macos');
      addTearDown(() => dir.deleteSync(recursive: true));
      final here = RoundingGoldenComparator(
        Uri.file('${dir.path}/x_test.dart'),
        onMacOS: false,
      );
      // Real time: a write that the guard let through would finish, rather
      // than hang in the test's fake one.
      final refused = await tester.runAsync(() async {
        try {
          await here.update(Uri.parse('never-written.png'), await png((_) {}));
        } on FlutterError catch (error) {
          return error;
        }
        return null;
      });
      expect(refused, tagIt);
      expect(File('${dir.path}/never-written.png').existsSync(), isFalse);
    });
  });

  testWidgets('another size is a change', (tester) async {
    final same = await tester.runAsync(() async {
      final golden = await png((_) {});
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
          .drawColor(const ui.Color(0xFF785028), ui.BlendMode.src);
      final image = await recorder.endRecording().toImage(side, side + 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return comparator.withinRounding(data!.buffer.asUint8List(), golden);
    });
    expect(same, isFalse);
  });
}
