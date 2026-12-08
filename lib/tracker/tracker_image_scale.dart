import 'dart:io';
import 'dart:typed_data';

/// Pixels of [file] per point of the screen it was taken on, by the density
/// the PNG names in its `pHYs` chunk: a Retina screenshot says 144 dpi and is
/// drawn at half its pixels, as large as it stood on that screen. 1 for a
/// PNG that names no density, for other kinds of picture and for a file that
/// cannot be read: a picture is then drawn a point per pixel, as before.
double trackerImageScale(File file) {
  RandomAccessFile? read;
  try {
    read = file.openSync();
    final signature = read.readSync(8);
    if (!_isPng(signature)) return 1;
    // Chunks run length, type, data and CRC; `pHYs` must come before the
    // first `IDAT`, so the walk stops there.
    while (true) {
      final head = read.readSync(8);
      if (head.length < 8) return 1;
      final length = ByteData.sublistView(head).getUint32(0);
      final type = String.fromCharCodes(head, 4, 8);
      if (type == 'IDAT' || type == 'IEND') return 1;
      if (type != 'pHYs') {
        read.setPositionSync(read.positionSync() + length + 4);
        continue;
      }
      if (length != 9) return 1;
      final data = read.readSync(9);
      if (data.length < 9) return 1;
      final view = ByteData.sublistView(data);
      final perMetre = view.getUint32(0);
      // Unit 1 is the metre; 0 says only the pixels' shape.
      if (data[8] != 1 || perMetre == 0) return 1;
      return trackerScaleOfDpi(perMetre * 0.0254);
    }
  } on FileSystemException {
    return 1;
  } finally {
    read?.closeSync();
  }
}

/// The scale a picture of [dpi] is drawn at: its dots per inch against the
/// 72 of a point, to two decimals so that 143.99 is 2. Never below 1: a
/// picture that names a lower density is drawn a point per pixel all the
/// same, not blown up past its pixels.
double trackerScaleOfDpi(double dpi) {
  final scale = (dpi / 72 * 100).round() / 100;
  return scale < 1 ? 1 : scale;
}

bool _isPng(Uint8List bytes) =>
    bytes.length == 8 &&
    bytes[0] == 0x89 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x4E &&
    bytes[3] == 0x47 &&
    bytes[4] == 0x0D &&
    bytes[5] == 0x0A &&
    bytes[6] == 0x1A &&
    bytes[7] == 0x0A;
