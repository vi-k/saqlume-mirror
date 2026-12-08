import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// A [LocalFileComparator] that lets an image differ from its golden by the
/// rounding of anti-aliasing, and by nothing else.
///
/// Curves and glyphs drawn on another macOS land a few pixels a step or so of
/// colour apart: the runner's macOS 15 against the golden's macOS 26 gave 2 to
/// 50 such pixels on the World's goldens, all but two of them at most 2 apart
/// and those two, one pixel inside the same letter, 11 apart. They failed
/// every night from October 2026. A real change to a picture moves colours
/// further or covers more than a sprinkle of pixels, so both bounds hold:
/// every pixel within [maxChannelDelta] and no more than [maxPixelShare] of
/// the image differing at all.
///
/// Off macOS it compares nothing and writes nothing: the goldens are drawn on
/// macOS, and another system's fonts and anti-aliasing fail them by up to 5%
/// of their pixels, while some pass only by luck of the bounds. CI runs the
/// cases tagged `macos` on its macOS runner and the rest on Linux; a golden
/// that reaches Linux is a case without the tag, and this says so.
class RoundingGoldenComparator extends LocalFileComparator {
  RoundingGoldenComparator(
    super.testFile, {
    this.maxChannelDelta = 16,
    this.maxPixelShare = 0.001,
    bool? onMacOS,
  }) : onMacOS = onMacOS ?? Platform.isMacOS;

  final int maxChannelDelta;
  final double maxPixelShare;

  /// Whether the goldens may be compared and written here.
  final bool onMacOS;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    _refuseOffMacOS(golden);
    final goldenBytes = await getGoldenBytes(golden);
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      goldenBytes,
    );
    if (result.passed ||
        await withinRounding(imageBytes, Uint8List.fromList(goldenBytes))) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) async {
    _refuseOffMacOS(golden);
    await super.update(golden, imageBytes);
  }

  void _refuseOffMacOS(Uri golden) {
    if (onMacOS) return;
    throw FlutterError(
      'Golden "$golden" is drawn on macOS, and this is '
      '${Platform.operatingSystem}: tag the case \'macos\' so that CI runs '
      'it on its macOS runner (docs/conventions.md).',
    );
  }

  /// Whether [test] and [master] are the same picture but for rounding.
  Future<bool> withinRounding(Uint8List test, Uint8List master) async {
    final a = await _pixels(test);
    final b = await _pixels(master);
    if (a == null || b == null) return false;
    if (a.width != b.width || a.height != b.height) return false;
    var differing = 0;
    for (var i = 0; i < a.rgba.length; i += 4) {
      var worst = 0;
      for (var k = 0; k < 4; k++) {
        final delta = (a.rgba[i + k] - b.rgba[i + k]).abs();
        if (delta > worst) worst = delta;
      }
      if (worst == 0) continue;
      if (worst > maxChannelDelta) return false;
      differing++;
    }
    return differing <= a.width * a.height * maxPixelShare;
  }

  static Future<({int width, int height, Uint8List rgba})?> _pixels(
    Uint8List bytes,
  ) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    codec.dispose();
    final image = frame.image;
    final data = await image.toByteData();
    final pixels = data == null
        ? null
        : (
            width: image.width,
            height: image.height,
            rgba: data.buffer.asUint8List(),
          );
    image.dispose();
    return pixels;
  }
}
