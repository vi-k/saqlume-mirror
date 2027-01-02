import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/marks/mark_place.dart';
import 'package:saqlume/marks/marked_picture.dart';
import 'package:saqlume/marks/marked_words.dart';

/// A PNG of one [colour], [width] by [height].
Future<Uint8List> pictureOf(
  int width,
  int height, [
  ui.Color colour = const ui.Color(0xFF2040C0),
]) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(colour, ui.BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// A remark [words] on a picture of [bytes], the file [source].
MarkRemark remarkOn(
  Uint8List bytes, {
  String source = '/work/login.png',
  String words = 'bigger',
  ui.Rect rect = const ui.Rect.fromLTWH(10, 10, 20, 20),
  bool page = false,
}) => MarkRemark(
  source: source,
  bytes: bytes,
  kind: 'png',
  rect: rect,
  words: words,
  page: page,
);

/// Pumps till [done]: the frames are drawn and written in real time, and
/// what waits for that goes on with the pumps.
Future<void> pumpUntilDrawn(WidgetTester tester, bool Function() done) async {
  for (var tries = 0; !done(); tries++) {
    if (tries == 200) fail('never drawn');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

/// A place of remarks that keeps what it was given.
final class FakeMarkPlace extends ChangeNotifier implements MarkPlace {
  final given = <MarkRemark>[];
  MarkRefusal? refused;

  /// What [add] ends with, and what it waits for.
  MarkRefusal? fails;
  Completer<void>? holds;

  @override
  List<MarkedPicture> marked = const [];

  void show(List<MarkedPicture> pictures) {
    marked = pictures;
    notifyListeners();
  }

  void refuse(MarkRefusal? refusal) {
    refused = refusal;
    notifyListeners();
  }

  @override
  String label(AppLocalizations words) => words.markToPrompt;

  @override
  MarkRefusal? refusal({String? source}) => refused;

  @override
  Future<MarkRefusal?> add(MarkRemark remark, AppLocalizations words) async {
    given.add(remark);
    await holds?.future;
    return fails;
  }
}
