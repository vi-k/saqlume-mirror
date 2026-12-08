import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_image_scale.dart';

/// A PNG's signature and chunks, with no real pixels: the scale reads only
/// the chunks before the first `IDAT`.
Uint8List _png(List<(String, List<int>)> chunks) {
  final bytes = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  for (final (type, data) in chunks) {
    final length = ByteData(4)..setUint32(0, data.length);
    bytes
      ..add(length.buffer.asUint8List())
      ..add(type.codeUnits)
      ..add(data)
      ..add([0, 0, 0, 0]);
  }
  return bytes.toBytes();
}

List<int> _phys(int perMetre, {int unit = 1}) {
  final data = ByteData(9)
    ..setUint32(0, perMetre)
    ..setUint32(4, perMetre)
    ..setUint8(8, unit);
  return data.buffer.asUint8List();
}

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tracker-scale'));
  tearDown(() => folder.deleteSync(recursive: true));

  File write(String name, List<int> bytes) =>
      File('${folder.path}/$name')..writeAsBytesSync(bytes);

  test('a Retina screenshot of 144 dpi is drawn at half its pixels', () {
    // 5669 pixels per metre, as macOS writes a Retina screenshot; an iCCP
    // chunk before it, as there.
    final file = write(
      'shot.png',
      _png([
        ('IHDR', List.filled(13, 0)),
        ('iCCP', List.filled(600, 1)),
        ('pHYs', _phys(5669)),
        ('IDAT', [0]),
      ]),
    );
    expect(trackerImageScale(file), 2);
  });

  test('a PNG of 72 dpi, or naming none, is drawn a point per pixel', () {
    expect(
      trackerImageScale(
        write(
          'flat.png',
          _png([
            ('pHYs', _phys(2835)),
            ('IDAT', [0]),
          ]),
        ),
      ),
      1,
    );
    expect(
      trackerImageScale(
        write(
          'none.png',
          _png([
            ('IHDR', List.filled(13, 0)),
            ('IDAT', [0]),
          ]),
        ),
      ),
      1,
    );
  });

  test('a density after the pixels, a shape only, or not a PNG says 1', () {
    expect(
      trackerImageScale(
        write(
          'late.png',
          _png([
            ('IDAT', [0]),
            ('pHYs', _phys(5669)),
          ]),
        ),
      ),
      1,
    );
    expect(
      trackerImageScale(
        write('shape.png', _png([('pHYs', _phys(5669, unit: 0))])),
      ),
      1,
    );
    expect(trackerImageScale(write('photo.jpg', [0xFF, 0xD8, 0xFF])), 1);
    expect(trackerImageScale(File('${folder.path}/gone.png')), 1);
  });

  test('a density below a point per pixel is not blown up', () {
    expect(trackerScaleOfDpi(36), 1);
    expect(trackerScaleOfDpi(216), 3);
  });
}
