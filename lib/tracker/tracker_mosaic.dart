import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// The pixels of [file] across and down, read from the head of the file:
/// PNG, JPEG, GIF and WebP. Null for another kind, for a file that cannot be read
/// and for one whose head says nothing a size can be read from.
Size? trackerImagePixels(File file) {
  RandomAccessFile? read;
  try {
    read = file.openSync();
    final head = read.readSync(30);
    if (head.length >= 24 &&
        head[0] == 0x89 &&
        head[1] == 0x50 &&
        head[2] == 0x4E &&
        head[3] == 0x47) {
      // The first chunk is IHDR: width and height, big-endian.
      final view = ByteData.sublistView(head);
      return _size(view.getUint32(16), view.getUint32(20));
    }
    if (head.length >= 10 &&
        head[0] == 0x47 &&
        head[1] == 0x49 &&
        head[2] == 0x46) {
      final view = ByteData.sublistView(head);
      return _size(
        view.getUint16(6, Endian.little),
        view.getUint16(8, Endian.little),
      );
    }
    if (head.length >= 2 && head[0] == 0xFF && head[1] == 0xD8) {
      return _jpegSize(read);
    }
    if (head.length >= 16 &&
        String.fromCharCodes(head, 0, 4) == 'RIFF' &&
        String.fromCharCodes(head, 8, 12) == 'WEBP') {
      return _webpSize(head);
    }
    return null;
  } on FileSystemException {
    return null;
  } finally {
    read?.closeSync();
  }
}

Size? _size(int width, int height) =>
    width > 0 && height > 0 ? Size(width.toDouble(), height.toDouble()) : null;

/// A WebP's size from its first chunk, which begins at byte 12: a lossy
/// key frame (`VP8 `), a lossless header (`VP8L`) or the canvas of an
/// extended file (`VP8X`).
Size? _webpSize(Uint8List head) {
  final view = ByteData.sublistView(head);
  switch (String.fromCharCodes(head, 12, 16)) {
    case 'VP8 ' when head.length >= 30:
      // After the frame tag, the start code 9D 01 2A, then each size in
      // fourteen bits and its scale in two.
      if (head[23] != 0x9D || head[24] != 0x01 || head[25] != 0x2A) {
        return null;
      }
      return _size(
        view.getUint16(26, Endian.little) & 0x3FFF,
        view.getUint16(28, Endian.little) & 0x3FFF,
      );
    case 'VP8L' when head.length >= 25:
      if (head[20] != 0x2F) return null;
      final bits = view.getUint32(21, Endian.little);
      return _size((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1);
    case 'VP8X' when head.length >= 30:
      int of(int at) => head[at] | head[at + 1] << 8 | head[at + 2] << 16;
      return _size(of(24) + 1, of(27) + 1);
    default:
      return null;
  }
}

/// Walks the JPEG's segments to the frame header, which holds the size.
Size? _jpegSize(RandomAccessFile read) {
  read.setPositionSync(2);
  while (true) {
    final marker = read.readSync(4);
    if (marker.length < 4 || marker[0] != 0xFF) return null;
    final kind = marker[1];
    final length = ByteData.sublistView(marker).getUint16(2);
    // SOF0 to SOF15, but for DHT, JPG and DAC, which share the range.
    final frame =
        kind >= 0xC0 &&
        kind <= 0xCF &&
        kind != 0xC4 &&
        kind != 0xC8 &&
        kind != 0xCC;
    if (frame) {
      final data = read.readSync(5);
      if (data.length < 5) return null;
      final view = ByteData.sublistView(data);
      return _size(view.getUint16(3), view.getUint16(1));
    }
    if (kind == 0xD9 || kind == 0xDA || length < 2) return null;
    read.setPositionSync(read.positionSync() + length - 2);
  }
}

/// One row of a mosaic: the pictures it holds by their index, the width of
/// each and the row's height, in points.
typedef TrackerMosaicRow = ({
  List<int> pictures,
  List<double> widths,
  double height,
});

/// A mosaic laid out: its rows and the room they take across and down.
typedef TrackerMosaic = ({
  double width,
  double height,
  List<TrackerMosaicRow> rows,
});

/// Pictures laid out as tiles, a point apart, in their order, in rows
/// (the owner's words of 2026-11-20: «красивой плиткой … между картинками
/// обязательно расстояние в 1pt, размер картинок можно немного обрезать, но
/// с сохранением примерных пропорций»).
///
/// [sizes] are the pictures' own sizes in points, null for one whose size
/// is not known. The pictures of a row share its height, and the rules are
/// the owner's of the same night:
///
/// - no picture is drawn larger than it is, and a small one stands at its
///   own size: «небольшие картинки желательно размещать как есть без
///   сжатия и точно без увеличения (но можно немного обрезать)». A picture
///   taller than its row loses up to [_crop] of its height round its middle
///   before it is made smaller; one past the proportions [_narrowest] and
///   [_widest] is cut toward them by as much and no more, «с сохранением
///   примерных пропорций»: three strips 5.7 times as wide as high, cut to
///   their middle at 2.5, were «картинки обрезаны» (the owner on the trial
///   of task 405, 2026-12-22);
/// - all the pictures stand at one scale, the largest that fits, so that
///   a set does not change shape at random as the room changes (see
///   [_laid]);
/// - a row need not reach the edge: «не страшно, если она будет стоять одна
///   в ряду, прижатая к краю»; the view stands a short row in the middle,
///   its pictures together. The mosaic is as wide as its widest row,
///   [width] at most, and [height] high at most;
/// - of the ways to break the pictures into rows, no more than [_rowLimit]
///   to a row, the one taken has the fewest rows of those whose scale is
///   [_rowsFirst] of the largest scale at least: across first, «давай тогда
///   укладывание по ширине сделаем приоритетным» (the owner's word of
///   2026-11-20, of two large paintings that stood one under the other, the
///   second at half the width of the first: «я бы разместил две таких
///   картинки в одном ряду»). Side by side, as «2x2», wins over a column
///   («если картинки можно разместить по горизонтали, зачем их размещать по
///   вертикали»), and a long strip loses («алгоритм пытается сделать
///   длинную вытянутую ленту»). Of ways with as many rows, the one taken
///   holds the most picture in the least room: the pictures' area times
///   the share of the room under the mosaic they fill, the room across
///   [width]; of ways as good, the narrower: «5 вертикальных картинок
///   разместились 4+1. я бы разместил их 3+2. высоту оба варианта
///   занимают одинаковую, так зачем расти в ширь?»;
/// - a mosaic that [height] holds back spreads across [widest], [width] if
///   not given, up to [_widerRowLimit] to a row, in the way that stands
///   its pictures the largest: «при таком кол-ве картинок мы упёрлись
///   в границу по высоте, но при этом у нас есть много места по ширине»
///   (the owner's word of 2026-11-20, of 24 screenshots in six rows of
///   four).
TrackerMosaic trackerMosaic(
  List<Size?> sizes, {
  required double width,
  required double height,
  double? widest,
  double gap = 1,
}) {
  if (sizes.isEmpty || width <= 0 || height <= 0) {
    return (width: 0, height: 0, rows: const []);
  }
  // Each picture as it stands at most: its own size, past the proportions
  // cut toward them by [_crop] at most; a size not known as a square a
  // third of the width.
  final own = [
    for (final size in sizes)
      if (size == null || size.width <= 0 || size.height <= 0)
        Size.square(width / 3)
      else
        Size(
          math.max(
            math.min(size.width, size.height * _widest),
            size.width * (1 - _crop),
          ),
          math.max(
            math.min(size.height, size.width / _narrowest),
            size.height * (1 - _crop),
          ),
        ),
  ];

  // How low each may stand in a taller row: [_crop] of its own height in
  // all, less what its proportion was cut by.
  final least = [
    for (final (i, size) in sizes.indexed)
      if (size == null || size.width <= 0 || size.height <= 0)
        1 - _crop
      else
        size.height * (1 - _crop) / own[i].height,
  ];
  final ways = [
    for (final breaks in _breaks(own.length, _rowLimit))
      _laid(own, least, breaks, width, height, gap),
  ];
  final largest = ways.fold(0.0, (most, way) => math.max(most, way.scale));
  final narrow = _rowsFirstOf(ways, largest, width);
  if (widest == null || widest <= width || narrow.height < height - _heldBack) {
    return narrow;
  }

  // Held back by the height: the way across [widest] that stands the
  // pictures the largest; of ways as large, the one of fewer rows, then
  // the narrower.
  ({TrackerMosaic mosaic, double scale})? wide;
  for (final breaks in _breaks(own.length, _widerRowLimit)) {
    final way = _laid(own, least, breaks, widest, height, gap);
    final best = wide;
    if (best == null ||
        way.scale > best.scale * (1 + _alike) ||
        (way.scale >= best.scale * (1 - _alike) &&
            (way.mosaic.rows.length < best.mosaic.rows.length ||
                (way.mosaic.rows.length == best.mosaic.rows.length &&
                    way.mosaic.width < best.mosaic.width - 1e-6)))) {
      wide = way;
    }
  }
  return wide!.scale > largest + 1e-9 ? wide.mosaic : narrow;
}

/// Of [ways], those whose scale is [_rowsFirst] of [largest] at least,
/// the one of fewest rows; of as many rows, the one that holds the most
/// picture in the least room across [width]; of ways as good, the
/// narrower.
TrackerMosaic _rowsFirstOf(
  List<({TrackerMosaic mosaic, double scale})> ways,
  double largest,
  double width,
) {
  TrackerMosaic? best;
  var bestScore = -1.0;
  for (final (:mosaic, :scale) in ways) {
    if (scale < largest * _rowsFirst - 1e-9) continue;
    var area = 0.0;
    for (final row in mosaic.rows) {
      for (final w in row.widths) {
        area += w * row.height;
      }
    }
    final score = area * area / (mosaic.height * width);
    final fewer = best == null || mosaic.rows.length < best.rows.length;
    final same = best != null && mosaic.rows.length == best.rows.length;
    // As good within [_alike]: the narrower.
    final alike = same && (score - bestScore).abs() <= bestScore * _alike;
    final better = alike
        ? mosaic.width < best.width - 1e-6
        : same && score > bestScore;
    if (fewer || better) {
      bestScore = score;
      best = mosaic;
    }
  }
  return best!;
}

/// One row of a mosaic on the console's grid: the pictures it holds by
/// their index, the columns of each one's tile, the rows the row takes,
/// and the columns before its first tile.
typedef TrackerGridMosaicRow = ({
  List<int> pictures,
  List<int> across,
  int down,
  int indent,
});

/// A mosaic on the console's grid: the columns and the rows it takes, and
/// its rows.
typedef TrackerGridMosaic = ({
  int across,
  int down,
  List<TrackerGridMosaicRow> rows,
});

/// [laid] on the console's grid of [cell]: each row's height and each
/// tile's width in whole cells, so that every tile and the mosaic stand in
/// whole cells. «при показе картинок подгоняй их размер под матрицу ячеек»
/// (the owner, 2026-11-28).
///
/// The [gap] between tiles stays inside a tile's cells: a tile not the last
/// of its row holds it at its right, a row not the last at its bottom. An
/// edge between tiles is rounded to the nearest cell where it stands in its
/// row, and an edge between rows where it stands in the mosaic, so that the
/// rounding does not add up: a row is as wide as laid out to the nearest
/// cell. A tile takes a cell at least. The mosaic takes [columns] and
/// [rows] at most: past them the widest tile of a row, or the highest row,
/// gives a cell up until it fits. Each row stands in the middle of the
/// mosaic, to a whole cell.
TrackerGridMosaic trackerMosaicOnGrid(
  TrackerMosaic laid, {
  required Size cell,
  required int columns,
  required int rows,
  double gap = 1,
}) {
  if (laid.rows.isEmpty || cell.isEmpty) {
    return (across: 0, down: 0, rows: const []);
  }
  final heights = _inCells(
    [for (final row in laid.rows) row.height],
    gap,
    cell.height,
    rows,
  );
  final widths = [
    for (final row in laid.rows) _inCells(row.widths, gap, cell.width, columns),
  ];
  int sum(List<int> cells) => cells.fold(0, (total, count) => total + count);
  final across = widths.fold(0, (most, row) => math.max(most, sum(row)));
  return (
    across: across,
    down: sum(heights),
    rows: [
      for (final (at, row) in laid.rows.indexed)
        (
          pictures: row.pictures,
          across: widths[at],
          down: heights[at],
          indent: (across - sum(widths[at])) ~/ 2,
        ),
    ],
  );
}

/// [sizes] in a line, [gap] apart, in whole cells of [length]: the gap
/// after each but the last in its cells, each edge rounded to the nearest
/// cell where it stands, a cell each at least; [most] in all at most, the
/// largest giving a cell up while one has a cell to spare.
List<int> _inCells(List<double> sizes, double gap, double length, int most) {
  final cells = <int>[];
  var edge = 0.0;
  var at = 0;
  for (final (index, size) in sizes.indexed) {
    edge += size + (index < sizes.length - 1 ? gap : 0);
    final next = math.max(at + 1, (edge / length + _slack).round());
    cells.add(next - at);
    at = next;
  }
  for (var total = at; total > most; total--) {
    var largest = 0;
    for (var index = 1; index < cells.length; index++) {
      if (cells[index] > cells[largest]) largest = index;
    }
    if (cells[largest] <= 1) break;
    cells[largest]--;
  }
  return cells;
}

/// What an edge a whole number of cells from the start may miss it by,
/// summed in floating point.
const _slack = 1e-6;

/// The ways to break [n] pictures into rows of [limit] at most, as the
/// count of each row; past [_tried] pictures, rows of one count only. The
/// fuller rows come first: of two ways as good, the one taken leaves the
/// short row last.
Iterable<List<int>> _breaks(int n, int limit) sync* {
  if (n > _tried) {
    for (var count = limit; count >= 1; count--) {
      yield [for (var left = n; left > 0; left -= count) math.min(count, left)];
    }
    return;
  }
  Iterable<List<int>> from(int left) sync* {
    if (left == 0) {
      yield const [];
      return;
    }
    for (var count = math.min(limit, left); count >= 1; count--) {
      for (final rest in from(left - count)) {
        yield [count, ...rest];
      }
    }
  }

  yield* from(n);
}

/// The pictures of [own] in rows of [counts], all of them at one scale,
/// the largest, no more than their own size, at which every row is no
/// wider than [width] and the rows no higher than [height].
///
/// One scale for all keeps a set steady: pictures alike stand alike, and
/// one row's pictures are not made smaller for another's to stand at their
/// size (the owner's word of 2026-11-20: «4 одинаковых картинки становятся
/// по разному … я бы ожидал какой-то стабильности»). A row is as tall as
/// its lowest picture; a taller one loses its height down to its share in
/// [least] and is made smaller past that. The scale comes with the mosaic.
({TrackerMosaic mosaic, double scale}) _laid(
  List<Size> own,
  List<double> least,
  List<int> counts,
  double width,
  double height,
  double gap,
) {
  final spans = <(int, int)>[];
  var at = 0;
  for (final count in counts) {
    spans.add((at, at + count));
    at += count;
  }
  final gaps = gap * (spans.length - 1);

  // The rows at [scale]: each row's height and its pictures' widths.
  List<TrackerMosaicRow> rowsAt(double scale) => [
    for (final (from, to) in spans)
      () {
        var h = double.infinity;
        for (var i = from; i < to; i++) {
          h = math.min(h, own[i].height * scale);
        }
        return (
          pictures: [for (var i = from; i < to; i++) i],
          widths: [
            for (var i = from; i < to; i++)
              own[i].width *
                  scale *
                  math.min(1.0, h / (own[i].height * scale * least[i])),
          ],
          height: h,
        );
      }(),
  ];
  double across(TrackerMosaicRow row) =>
      row.widths.fold(0.0, (sum, w) => sum + w) +
      gap * (row.pictures.length - 1);
  double down(List<TrackerMosaicRow> rows) =>
      rows.fold(0.0, (sum, row) => sum + row.height) + gaps;
  bool fits(List<TrackerMosaicRow> rows) =>
      down(rows) <= height && rows.every((row) => across(row) <= width);

  var rows = rowsAt(1);
  var scale = 1.0;
  if (!fits(rows)) {
    var low = 0.0;
    var high = 1.0;
    for (var round = 0; round < 40; round++) {
      final mid = (low + high) / 2;
      if (fits(rowsAt(mid))) {
        low = mid;
      } else {
        high = mid;
      }
    }
    rows = rowsAt(low);
    scale = low;
  }
  return (
    mosaic: (
      width: rows.fold(0.0, (most, row) => math.max(most, across(row))),
      height: down(rows),
      rows: rows,
    ),
    scale: scale,
  );
}

/// How much smaller than at the largest scale the pictures may stand for
/// fewer rows: a quarter. Four alike screenshots that stand two by two at
/// their own size do not go into one row at 0.62 of it.
const _rowsFirst = 0.75;

/// How near two ways' scores are to count as one, a share of the better.
const _alike = 0.01;

/// The share of its height a picture taller than its row may lose round
/// its middle before it is made smaller: «можно немного обрезать».
const _crop = 0.15;

/// The proportions a tile keeps at most: a picture narrower or wider is
/// cropped toward them, by [_crop] of its width or height at most.
const _narrowest = 0.5;
const _widest = 2.5;

/// The pictures a row holds at most, and how many pictures every way to
/// break them into rows is tried for.
const _rowLimit = 4;
const _tried = 9;

/// The pictures a row holds at most when the height holds the mosaic back
/// and it spreads across the room there is.
const _widerRowLimit = 8;

/// How near the height a mosaic stands to count as held back by it.
const _heldBack = 1.0;
