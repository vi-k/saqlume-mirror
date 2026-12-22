import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_mosaic.dart';

void main() {
  group('trackerImagePixels', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('mosaic'));
    tearDown(() => dir.deleteSync(recursive: true));

    File file(String name, List<int> bytes) =>
        File('${dir.path}/$name')..writeAsBytesSync(bytes);

    test('reads a PNG from its IHDR', () {
      final head = ByteData(24)
        ..setUint32(0, 0x89504E47)
        ..setUint32(4, 0x0D0A1A0A)
        ..setUint32(8, 13)
        ..setUint32(12, 0x49484452)
        ..setUint32(16, 640)
        ..setUint32(20, 480);
      expect(
        trackerImagePixels(file('a.png', head.buffer.asUint8List())),
        const Size(640, 480),
      );
    });

    test('reads a GIF from its screen descriptor', () {
      expect(
        trackerImagePixels(
          file('a.gif', [...'GIF89a'.codeUnits, 0x20, 0x01, 0xC8, 0x00]),
        ),
        const Size(288, 200),
      );
    });

    test('walks a JPEG to its frame header', () {
      expect(
        trackerImagePixels(
          file('a.jpg', [
            0xFF, 0xD8, //
            // An APP0 of four bytes of data, passed over.
            0xFF, 0xE0, 0x00, 0x06, 1, 2, 3, 4, //
            // SOF0: precision, then height 300 and width 400.
            0xFF, 0xC0, 0x00, 0x11, 0x08, 0x01, 0x2C, 0x01, 0x90, //
          ]),
        ),
        const Size(400, 300),
      );
    });

    // «в комментарии вижу только текст картинки, а не саму картинку»
    // (the owner, 2026-12-01, task 43): a WebP's size did not read, and
    // the feed drew its name in its place.
    List<int> webp(String chunk, List<int> data) => [
      ...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits, //
      ...chunk.codeUnits, 0, 0, 0, 0, ...data,
    ];

    test('reads a lossy WebP from its key frame', () {
      expect(
        trackerImagePixels(
          file(
            'a.webp',
            webp('VP8 ', [
              0x10, 0x4A, 0x24, 0x9D, 0x01, 0x2A, //
              // 1888 and 1810, little-endian, scale bits clear.
              0x60, 0x07, 0x12, 0x07,
            ]),
          ),
        ),
        const Size(1888, 1810),
      );
    });

    test('reads a lossless WebP from its header bits', () {
      // 640 - 1 and 480 - 1, fourteen bits each, after the signature.
      const bits = (640 - 1) | ((480 - 1) << 14);
      expect(
        trackerImagePixels(
          file(
            'a.webp',
            webp('VP8L', [
              0x2F,
              bits & 0xFF,
              (bits >> 8) & 0xFF,
              (bits >> 16) & 0xFF,
              (bits >> 24) & 0xFF,
            ]),
          ),
        ),
        const Size(640, 480),
      );
    });

    test('reads an extended WebP from its canvas', () {
      expect(
        trackerImagePixels(
          file(
            'a.webp',
            webp('VP8X', [
              0, 0, 0, 0, //
              // 300 - 1 and 200 - 1, 24 bits each, little-endian.
              0x2B, 0x01, 0x00, 0xC7, 0x00, 0x00,
            ]),
          ),
        ),
        const Size(300, 200),
      );
    });

    test('says nothing of another kind or a missing file', () {
      expect(trackerImagePixels(file('a.txt', 'hello'.codeUnits)), isNull);
      expect(trackerImagePixels(File('${dir.path}/none.png')), isNull);
    });
  });

  group('trackerMosaic', () {
    List<int> counts(TrackerMosaic laid) => [
      for (final row in laid.rows) row.pictures.length,
    ];
    double across(TrackerMosaicRow row) =>
        row.widths.fold<double>(0, (sum, w) => sum + w) +
        (row.pictures.length - 1);

    // Every tile within the mosaic, the mosaic within its room, and no
    // picture larger than it is.
    void fits(TrackerMosaic laid, List<Size> own, double width, double high) {
      expect(laid.width, lessThanOrEqualTo(width + 0.01));
      expect(laid.height, lessThanOrEqualTo(high + 0.01));
      for (final row in laid.rows) {
        expect(across(row), lessThanOrEqualTo(laid.width + 0.01));
        for (final (i, picture) in row.pictures.indexed) {
          expect(row.widths[i], lessThanOrEqualTo(own[picture].width + 0.01));
          expect(row.height, lessThanOrEqualTo(own[picture].height + 0.01));
        }
      }
      expect(
        laid.height,
        closeTo(
          laid.rows.fold<double>(0, (sum, row) => sum + row.height) +
              laid.rows.length -
              1,
          0.01,
        ),
      );
    }

    // The owner's word of 2026-11-20: «в первой задаче сейчас последнее
    // сообщение с 4 одинаковыми картинками. что мешает разместить их 2x2,
    // почему они вертикально?» — four Retina screenshots of 484 by 278.
    test('four alike stand two by two, at their own size', () {
      const own = [
        Size(242, 139),
        Size(242, 139),
        Size(242, 139),
        Size(242, 139),
      ];
      final laid = trackerMosaic(own, width: 600, height: 480);
      expect(counts(laid), [2, 2]);
      for (final row in laid.rows) {
        expect(row.height, 139);
        expect(row.widths, [242, 242]);
      }
      expect(laid.width, 485);
      expect(laid.height, 279);
      // In less room too: side by side, smaller, not a column.
      final narrow = trackerMosaic(own, width: 400, height: 480);
      expect(counts(narrow), [2, 2]);
      fits(narrow, own, 400, 480);
    });

    // «сейчас при изменении доступной ширины происходит что-то странное -
    // 4 одинаковых картинки становятся по разному. сначала они 2+2, уменьшая
    // дальше получаю 1+1+2, уменьшая ещё - 2+1+1».
    test('four alike stand alike at every width', () {
      final own = List.filled(4, const Size(242, 139));
      for (var width = 150.0; width <= 700; width += 5) {
        final laid = trackerMosaic(own, width: width, height: 480);
        final rows = counts(laid).toSet();
        expect(rows, hasLength(1), reason: 'at $width: ${counts(laid)}');
        // One scale for all: every tile the same.
        final tiles = {
          for (final row in laid.rows)
            for (final w in row.widths) (w.toStringAsFixed(3), row.height),
        };
        expect(tiles, hasLength(1), reason: 'at $width');
        fits(laid, own, width, 480);
      }
    });

    // «если картинки 3, а в ряду можно разместить только две, и увеличить
    // третью уже нельзя, не страшно, если она будет стоять одна в ряду,
    // прижатая к краю».
    test('a third that does not fit stands alone at its own size', () {
      const own = [Size(180, 120), Size(180, 120), Size(180, 120)];
      final laid = trackerMosaic(own, width: 400, height: 480);
      expect(counts(laid), [2, 1]);
      expect(laid.rows.last.widths, [180]);
      expect(laid.rows.last.height, 120);
      expect(laid.width, 361);
      fits(laid, own, 400, 480);
    });

    // «алгоритм пытается сделать длинную вытянутую ленту».
    test('small pictures do not run down in a strip', () {
      final own = List.filled(6, const Size(100, 75));
      final laid = trackerMosaic(own, width: 600, height: 480);
      expect(laid.rows.length, lessThanOrEqualTo(2));
      // Each at its own size.
      for (final row in laid.rows) {
        expect(row.height, 75);
      }
      fits(laid, own, 600, 480);
    });

    // «я бы разместил две таких картинки в одном ряду», «давай тогда
    // укладывание по ширине сделаем приоритетным»: two paintings of 6772 by
    // 4641 and 3840 by 2506 pixels stood one under the other, the second
    // half as wide as the first.
    test('large pictures stand side by side when they lose little', () {
      const own = [Size(6772, 4641), Size(3840, 2506)];
      for (final width in const <double>[455, 600]) {
        final laid = trackerMosaic(own, width: width, height: 480);
        expect(counts(laid), [2], reason: 'at $width');
        fits(laid, own, width, 480);
        expect(laid.width, greaterThan(width - 2));
      }
    });

    // «что делать, если картинки вертикальные? я не хочу, чтобы они
    // вставали по ширине - они тогда будут слишком высокими»: side by side,
    // they stand lower than one under the other, and no higher than the
    // mosaic.
    test('tall pictures stand side by side, no higher than the mosaic', () {
      const own = [Size(1000, 2000), Size(1000, 2000)];
      final laid = trackerMosaic(own, width: 455, height: 480);
      expect(counts(laid), [2]);
      expect(laid.height, lessThanOrEqualTo(480));
      fits(laid, own, 455, 480);
    });

    // «5 вертикальных картинок разместились 4+1. я бы разместил их 3+2.
    // высоту оба варианта занимают одинаковую, так зачем расти в ширь?»
    test('as high either way, the narrower mosaic is taken', () {
      final own = List.filled(5, const Size(1000, 2000));
      for (final width in const <double>[600, 800]) {
        final laid = trackerMosaic(own, width: width, height: 480);
        expect(counts(laid), [3, 2], reason: 'at $width');
        fits(laid, own, width, 480);
      }
    });

    test('large pictures stand one under another, as large as fits', () {
      const own = [Size(800, 500), Size(800, 500)];
      final laid = trackerMosaic(own, width: 400, height: 480);
      expect(counts(laid), [1, 1]);
      fits(laid, own, 400, 480);
      expect(laid.width, greaterThan(350));
    });

    // «небольшие картинки желательно размещать как есть без сжатия … (но
    // можно немного обрезать)».
    test('a picture a little taller than its row is cropped, not shrunk', () {
      const own = [Size(200, 100), Size(200, 115)];
      final laid = trackerMosaic(own, width: 600, height: 480);
      expect(counts(laid), [2]);
      expect(laid.rows.single.height, 100);
      expect(laid.rows.single.widths, [200, 200]);
    });

    // «можно немного обрезать, но с сохранением примерных пропорций» (the
    // owner, 2026-11-20), and of three strips cut to their middle on the
    // trial of task 405: «картинки обрезаны»; «обрезать немного, в ленте
    // и Беседе» (2026-12-22).
    test('a proportion past the limits loses a little of it, no more', () {
      // A strip four times as tall as wide, a panorama five times as wide,
      // and three strips 5.7 times as wide, as the owner sent them.
      for (final own in const [
        [Size(100, 400), Size(500, 100)],
        [Size(239, 42), Size(239, 42), Size(239, 42)],
      ]) {
        final laid = trackerMosaic(own, width: 600, height: 480);
        for (final row in laid.rows) {
          for (final (i, picture) in row.pictures.indexed) {
            final ratio = row.widths[i] / row.height;
            final its = own[picture].width / own[picture].height;
            expect(ratio / its, inInclusiveRange(0.85 - 0.01, 1 / 0.85 + 0.01));
            expect(row.widths[i], lessThanOrEqualTo(own[picture].width + 0.01));
          }
        }
      }
    });

    test('a mixed set keeps every rule', () {
      const own = [
        Size(242, 139),
        Size(800, 500),
        Size(60, 120),
        Size(1200, 300),
        Size(195, 422),
        Size(300, 300),
        Size(100, 75),
      ];
      for (final width in const <double>[200, 400, 600]) {
        final laid = trackerMosaic(own, width: width, height: 480);
        expect(laid.rows.expand((row) => row.pictures), [0, 1, 2, 3, 4, 5, 6]);
        expect(laid.rows.every((row) => row.pictures.length <= 4), isTrue);
        fits(laid, own, width, 480);
      }
    });

    test('many pictures still take no more than four to a row', () {
      final own = List.filled(14, const Size(120, 90));
      final laid = trackerMosaic(own, width: 600, height: 480);
      expect(laid.rows.every((row) => row.pictures.length <= 4), isTrue);
      expect(laid.rows.expand((row) => row.pictures), hasLength(14));
      fits(laid, own, 600, 480);
    });

    // «при таком кол-ве картинок мы упёрлись в границу по высоте, но при
    // этом у нас есть много места по ширине» (2026-11-20, 24 screenshots
    // four to a row in six rows).
    test('pictures the height holds back spread across the room there is', () {
      final own = List.filled(24, const Size(1440, 1000));
      final narrow = trackerMosaic(own, width: 600, height: 480);
      expect(narrow.height, closeTo(480, 1));
      final wide = trackerMosaic(own, width: 600, widest: 800, height: 480);
      expect(wide.width, greaterThan(600));
      fits(wide, own, 800, 480);
      expect(wide.rows.length, lessThan(narrow.rows.length));
      expect(wide.rows.first.height, greaterThan(narrow.rows.first.height));
      expect(wide.rows.expand((row) => row.pictures), hasLength(24));

      // Pictures the height does not hold back keep to the width.
      final two = [const Size(1440, 1000), const Size(1440, 1000)];
      final laid = trackerMosaic(two, width: 600, widest: 800, height: 480);
      expect(laid.width, lessThanOrEqualTo(600));
    });

    test('a size not known stands as a square, nothing to lay out is none', () {
      final unknown = trackerMosaic(
        const [null, null],
        width: 600,
        height: 480,
      );
      for (final row in unknown.rows) {
        for (final w in row.widths) {
          expect(w, closeTo(row.height, 0.01));
        }
      }
      expect(trackerMosaic(const [], width: 400, height: 480).rows, isEmpty);
    });
  });

  // «при показе картинок подгоняй их размер под матрицу ячеек» (the owner,
  // 2026-11-28).
  group('trackerMosaicOnGrid', () {
    const cell = Size(8, 16);
    int sum(List<int> cells) => cells.fold(0, (total, count) => total + count);
    double across(TrackerMosaicRow row) =>
        row.widths.fold<double>(0, (total, w) => total + w) +
        (row.pictures.length - 1);

    // Every tile a cell at least, every row in the middle of the mosaic to
    // a cell, the mosaic as wide as its widest row and as high as its rows,
    // [columns] by [rows] at most.
    void onGrid(
      TrackerMosaic laid,
      TrackerGridMosaic tiles, {
      required int columns,
      required int rows,
    }) {
      expect(tiles.rows, hasLength(laid.rows.length));
      expect(tiles.across, lessThanOrEqualTo(columns));
      expect(tiles.down, lessThanOrEqualTo(rows));
      expect(tiles.down, sum([for (final row in tiles.rows) row.down]));
      expect(
        tiles.across,
        [for (final row in tiles.rows) sum(row.across)].reduce(math.max),
      );
      for (final (at, row) in tiles.rows.indexed) {
        expect(row.pictures, laid.rows[at].pictures);
        expect(row.down, greaterThanOrEqualTo(1));
        expect(row.across, everyElement(greaterThanOrEqualTo(1)));
        expect(row.across, hasLength(row.pictures.length));
        expect(
          tiles.across - sum(row.across) - 2 * row.indent,
          inInclusiveRange(0, 1),
        );
      }
    }

    test('edges are rounded where they stand, the rounding not adding up', () {
      // Five alike in two rows, three and two: each row within half a cell
      // of its width laid out, the gaps in it, and the mosaic of its height.
      final laid = trackerMosaic(
        List.filled(5, const Size(203, 157)),
        width: 600,
        height: 480,
      );
      final tiles = trackerMosaicOnGrid(
        laid,
        cell: cell,
        columns: 75,
        rows: 30,
      );
      onGrid(laid, tiles, columns: 75, rows: 30);
      for (final (at, row) in tiles.rows.indexed) {
        expect(
          sum(row.across) * cell.width,
          closeTo(across(laid.rows[at]), cell.width / 2),
        );
        for (final (i, count) in row.across.indexed) {
          // A tile within a cell of its own width and its gap.
          expect(
            count * cell.width,
            closeTo(laid.rows[at].widths[i], cell.width + 1),
          );
        }
      }
      expect(tiles.down * cell.height, closeTo(laid.height, cell.height / 2));
    });

    test('a short row stands in the middle, to a cell', () {
      final laid = trackerMosaic(
        List.filled(3, const Size(280, 180)),
        width: 600,
        height: 480,
      );
      expect([for (final row in laid.rows) row.pictures.length], [2, 1]);
      final tiles = trackerMosaicOnGrid(
        laid,
        cell: cell,
        columns: 75,
        rows: 30,
      );
      onGrid(laid, tiles, columns: 75, rows: 30);
      // 280 and a point, 35 columns and a point; 561 points, 70 columns.
      expect(tiles.rows.first.across, [35, 35]);
      expect(tiles.rows.last.across, [35]);
      expect(tiles.rows.last.indent, 17);
      expect(tiles.across, 70);
    });

    test('a mosaic past the room gives up cells till it fits', () {
      final laid = trackerMosaic(
        List.filled(2, const Size(300, 300)),
        width: 600,
        height: 480,
      );
      final tiles = trackerMosaicOnGrid(
        laid,
        cell: cell,
        columns: 70,
        rows: 10,
      );
      onGrid(laid, tiles, columns: 70, rows: 10);
      expect(tiles.across, 70);
      expect(tiles.down, 10);
      // The widest gave first: the tiles as alike as they were.
      final [one, two] = tiles.rows.single.across;
      expect((one - two).abs(), lessThanOrEqualTo(1));

      // No room at all: a cell each all the same.
      final none = trackerMosaicOnGrid(laid, cell: cell, columns: 0, rows: 0);
      expect(none.rows.single.across, [1, 1]);
      expect(none.down, 1);
    });

    test('nothing laid out is nothing on the grid', () {
      final none = trackerMosaicOnGrid(
        trackerMosaic(const [], width: 600, height: 480),
        cell: cell,
        columns: 75,
        rows: 30,
      );
      expect(none.rows, isEmpty);
      expect((none.across, none.down), (0, 0));
    });
  });
}
