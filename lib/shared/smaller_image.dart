import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// A size in whole pixels.
typedef PixelSize = ({int width, int height});

/// The picture of a file, made [smaller] as it is read, and kept in Flutter's
/// cache of images at that size: a screenshot kept whole is 17 MB.
///
/// Flutter's own way, `cacheWidth` ([ResizeImage]), leaves it to the decoder,
/// which blends four neighbouring points for each pixel and drops the rest:
/// a sheet six times smaller lost strokes of its words (tasks 517 and 597).
/// Here the decoder does only what drops nothing ([_decodedAt]), and what is
/// left is drawn with every point counted.
base class SmallerFileImage extends FileImage {
  const SmallerFileImage(super.file, {super.scale, this.smaller});

  /// The size it is made; the file's own when null. A picture no larger
  /// stays as it is.
  final PixelSize? smaller;

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) {
    final smaller = this.smaller;
    if (smaller == null) return super.loadImage(key, decode);
    return super.loadImage(key, (buffer, {getTargetSize}) async {
      final codec = await decode(
        buffer,
        getTargetSize: (width, height) {
          final to = _decodedAt((width: width, height: height), smaller);
          return ui.TargetImageSize(width: to.width, height: to.height);
        },
      );
      // The frames of one that moves are shown as they are, one at a time.
      return codec.frameCount > 1 ? codec : _SmallerCodec(codec, smaller);
    });
  }

  @override
  bool operator ==(Object other) =>
      super == other && other is SmallerFileImage && other.smaller == smaller;

  @override
  int get hashCode => Object.hash(super.hashCode, smaller);
}

/// Whether four points blended for each pixel are enough to make [from] into
/// [to]. A point halfway between two pixels has 2 - n of the weight of one
/// under a pixel, n times smaller: at one and a half, three quarters of its
/// share, and next to none just short of two.
bool _blends(PixelSize from, PixelSize to) =>
    2 * from.width <= 3 * to.width && 2 * from.height <= 3 * to.height;

/// The size a picture of [whole] is decoded at to be made [smaller] after:
/// that size when it is little smaller; half of [whole] when it halves
/// evenly, each point in one four of them, which keeps a quarter of it in
/// memory; else [whole]. Half of an odd size is a little off two, and drops
/// strokes in the middle.
PixelSize _decodedAt(PixelSize whole, PixelSize smaller) {
  if (whole.width <= smaller.width && whole.height <= smaller.height) {
    return whole;
  }
  if (_blends(whole, smaller)) return smaller;
  final halves =
      whole.width.isEven &&
      whole.height.isEven &&
      whole.width >= 2 * smaller.width &&
      whole.height >= 2 * smaller.height;
  return halves ? (width: whole.width ~/ 2, height: whole.height ~/ 2) : whole;
}

/// The one frame of [_decoded], drawn [_smaller].
final class _SmallerCodec implements ui.Codec {
  const _SmallerCodec(this._decoded, this._smaller);

  final ui.Codec _decoded;
  final PixelSize _smaller;

  @override
  int get frameCount => _decoded.frameCount;

  @override
  int get repetitionCount => _decoded.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    final frame = await _decoded.getNextFrame();
    final image = frame.image;
    final (:width, :height) = _smaller;
    if (image.width <= width && image.height <= height) return frame;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset.zero & Size(width.toDouble(), height.toDouble()),
      ui.Paint()
        // Past a blend of four, of its copies made smaller by halves.
        ..filterQuality =
            _blends((width: image.width, height: image.height), _smaller)
            ? FilterQuality.low
            : FilterQuality.medium,
    );
    final drawing = recorder.endRecording();
    try {
      return _SmallerFrame(
        frame.duration,
        await drawing.toImage(width, height),
      );
    } finally {
      drawing.dispose();
      image.dispose();
    }
  }

  @override
  void dispose() => _decoded.dispose();
}

final class _SmallerFrame implements ui.FrameInfo {
  const _SmallerFrame(this.duration, this.image);

  @override
  final Duration duration;

  @override
  final ui.Image image;
}
