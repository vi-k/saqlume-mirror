/// Files of pictures the cases of task 517 write.
library;

import 'dart:io';
import 'dart:typed_data';

/// A PNG [width] by [height] pixels of one [colour], `0xRRGGBB`, naming its
/// density when it is of a screen of [dpi]; with [checked], every other pixel
/// is black.
Uint8List pngOf(
  int width,
  int height, {
  int colour = 0x3070C0,
  int? dpi,
  bool checked = false,
}) {
  final row = BytesBuilder();
  Uint8List line(int y) {
    row.addByte(0);
    for (var x = 0; x < width; x++) {
      final ink = checked && (x + y).isOdd ? 0 : colour;
      row.add([ink >> 16 & 0xFF, ink >> 8 & 0xFF, ink & 0xFF]);
    }
    return row.takeBytes();
  }

  final lines = [line(0), line(1)];
  final raw = BytesBuilder();
  for (var y = 0; y < height; y++) {
    raw.add(lines[y % 2]);
  }
  Uint8List words(List<int> values) {
    final data = ByteData(4 * values.length);
    for (final (i, value) in values.indexed) {
      data.setUint32(4 * i, value);
    }
    return data.buffer.asUint8List();
  }

  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    return [
      ...words([data.length]),
      ...body,
      ...words([_crc(body)]),
    ];
  }

  final perMetre = dpi == null ? 0 : (dpi / 0.0254).round();
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [
      ...words([width, height]),
      8, 2, 0, 0, 0, //
    ]),
    if (dpi != null)
      ...chunk('pHYs', [
        ...words([perMetre, perMetre]),
        1,
      ]),
    ...chunk('IDAT', zlib.encode(raw.takeBytes())),
    ...chunk('IEND', const []),
  ]);
}

int _crc(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = crc & 1 == 1 ? 0xEDB88320 ^ (crc >>> 1) : crc >>> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}
