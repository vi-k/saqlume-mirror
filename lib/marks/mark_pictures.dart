import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../shared/picture_intake.dart' show largestPicture;
import 'mark_painter.dart';
import 'marked_picture.dart';

/// Where the clean copies of the pictures remarks were made on are kept, for
/// every field that takes remarks: `place-marks/` beside the folder of its
/// drafts, [directory].
String placeMarksFolder(String directory) =>
    '${folderOver(directory)}/place-marks';

/// The folder [directory] stands in.
String folderOver(String directory) {
  final cut = directory.lastIndexOf('/');
  return cut < 0 ? '.' : directory.substring(0, cut);
}

/// What drawing the frames on a picture gave.
@immutable
sealed class MarksDrawn {
  const MarksDrawn();
}

/// The picture with the frames that live drawn on it, in a file of its own;
/// with none alive, no file.
final class MarksOnPicture extends MarksDrawn {
  const MarksOnPicture(this.picture);

  final MarkedPicture picture;
}

/// Larger than a field takes however small it was made.
final class MarksTooLarge extends MarksDrawn {
  const MarksTooLarge();
}

/// The clean copy did not read, or the picture was not written.
final class MarksUnwritten extends MarksDrawn {
  const MarksUnwritten();
}

/// The pictures remarks are made on: their clean copies, in [folder], and
/// the same with the frames drawn, which go with the words.
final class MarkPictures {
  MarkPictures(this.folder, {this.largest = largestPicture});

  /// The clean copies' folder, theirs alone: the folders of the fields'
  /// pastes sweep what they do not know.
  final String folder;

  /// The most bytes a picture drawn may have.
  final int largest;

  /// The longest side a picture is drawn at: past it a graphics card draws
  /// no picture at all, and an agent gets any made smaller anyway.
  static const longest = 8192;

  static final _random = math.Random.secure();

  static String _name(String kind) =>
      'mark-${clock.now().microsecondsSinceEpoch}-'
      '${_random.nextInt(1 << 32).toRadixString(16)}.$kind';

  /// A clean copy of a picture's [bytes], a file of [kind], and its size in
  /// pixels as it is shown; null where they are no picture or nothing was
  /// written.
  Future<({String path, int width, int height})?> keep(
    Uint8List bytes, {
    required String kind,
  }) async {
    try {
      final image = await _firstFrame(bytes);
      final (width, height) = (image.width, image.height);
      image.dispose();
      final path = '$folder/${_name(kind)}';
      await _write(path, bytes);
      return (path: path, width: width, height: height);
    } on Exception {
      return null;
    }
  }

  /// [picture] with the frames that live in [text] drawn on it, a new file
  /// in the folder [into]: its thumbnail and its place for a picture are
  /// kept by the path, and under the old one would stay as they were.
  Future<MarksDrawn> draw(
    MarkedPicture picture,
    String text, {
    required String into,
  }) async {
    final living = picture.living(text);
    if (living.isEmpty) {
      return MarksOnPicture(picture.withDrawn(null, const []));
    }
    ui.Image? clean;
    try {
      clean = await _firstFrame(await File(picture.clean).readAsBytes());
      var scale = math.min(1.0, longest / math.max(clean.width, clean.height));
      // Half as large, three times at most: a photograph of a phone fits.
      for (var tries = 0; tries < 4; tries++, scale /= 2) {
        final png = await _drawn(clean, living, scale);
        if (png.length > largest) continue;
        final path = '$into/${_name('png')}';
        await _write(path, png);
        return MarksOnPicture(
          picture.withDrawn(path, [for (final mark in living) mark.number]),
        );
      }
      return const MarksTooLarge();
    } on Exception {
      return const MarksUnwritten();
    } finally {
      clean?.dispose();
    }
  }

  static Future<ui.Image> _firstFrame(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List> _drawn(
    ui.Image clean,
    List<PlaceMark> marks,
    double scale,
  ) async {
    final width = math.max(1, (clean.width * scale).round());
    final height = math.max(1, (clean.height * scale).round());
    final size = ui.Size(width.toDouble(), height.toDouble());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      clean,
      ui.Offset.zero & ui.Size(clean.width * 1.0, clean.height * 1.0),
      ui.Offset.zero & size,
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    paintMarks(
      canvas,
      [
        for (final PlaceMark(:number, :rect) in marks)
          (
            number: number,
            rect: ui.Rect.fromLTRB(
              rect.left * scale,
              rect.top * scale,
              rect.right * scale,
              rect.bottom * scale,
            ),
          ),
      ],
      size: size,
      unit: markUnit(size),
    );
    final recorded = recorder.endRecording();
    try {
      final image = await recorded.toImage(width, height);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw const FormatException('no png');
        return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      recorded.dispose();
    }
  }

  /// Whole or not at all: a window quit midway leaves no half of a picture
  /// under a name a draft has.
  static Future<void> _write(String path, Uint8List bytes) async {
    final next = File('$path.next');
    await next.parent.create(recursive: true);
    await next.writeAsBytes(bytes, flush: true);
    await next.rename(path);
  }

  /// Deletes the clean copies older than [kept] that are not [named] by any
  /// draft: as the window quits, every draft on the disk by then.
  void sweep(Set<String> named, Duration kept, {DateTime? now}) {
    final at = now ?? clock.now();
    try {
      for (final file in Directory(folder).listSync().whereType<File>()) {
        if (named.contains(file.path)) continue;
        try {
          if (at.difference(file.lastModifiedSync()) > kept) file.deleteSync();
        } on FileSystemException {
          // Gone already.
        }
      }
    } on FileSystemException {
      // No remark made yet.
    }
  }
}
