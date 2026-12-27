import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/desktop_pictures.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';

import '../../support/fake_native_host.dart';

/// Linux's pictures (task 112): what the runner's portal answers, and the
/// screen's pixels made its points.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  LinuxDesktopPictures pictures() => LinuxDesktopPictures(
    window: GlobalKey(),
    onAsking: (_, _) {},
    onAsked: (_) {},
  );

  test('the dialog\'s picture is its file, a refusal none, a failure a '
      'failure', () async {
    final host = FakeNativeHost()
      ..reply('screenshot', {
        'result': 'taken',
        'uri': 'file:///home/dev/Pictures/Screenshot%201.png',
      });
    expect(await pictures().pick(), '/home/dev/Pictures/Screenshot 1.png');
    host.reply('screenshot', {'result': 'cancelled'});
    expect(await pictures().pick(), isNull);
    host.reply('screenshot', {'result': 'failed', 'reason': 'busy'});
    await expectLater(pictures().pick(), throwsA(isA<CaptureFailure>()));
  });

  test('a picture is made its points, and the file goes', () async {
    final folder = Directory.systemTemp.createTempSync('pictures');
    addTearDown(() => folder.deleteSync(recursive: true));
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 40, 20),
      Paint()..color = const Color(0xff336699),
    );
    final image = await recorder.endRecording().toImage(40, 20);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final smaller = await LinuxDesktopPictures.shrink(
      png.buffer.asUint8List(),
      2,
    );
    final codec = await ui.instantiateImageCodec(smaller);
    final frame = await codec.getNextFrame();
    expect((frame.image.width, frame.image.height), (20, 10));

    final file = File('${folder.path}/s.png')
      ..writeAsBytesSync(png.buffer.asUint8List());
    final read = await pictures().read(file.path, 2);
    expect(read.length, png.lengthInBytes, reason: 'scale 2 is as taken');
    // Nobody waits for the file to go, and on a busy Mac it goes later.
    final waited = Stopwatch()..start();
    while (file.existsSync() && waited.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(file.existsSync(), isFalse);
  });
}
