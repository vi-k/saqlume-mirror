import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// The points of a picture, four bytes each: red, green, blue and alpha,
/// the colours multiplied by it, as `ui.ImageByteFormat.rawRgba` gives them.
/// So what no eye sees, the colour of a clear point, is no difference.
typedef PicturePoints = ({Uint8List bytes, int width, int height});

/// A place in a picture, in its points from the upper left corner.
typedef PictureBox = ({int left, int top, int right, int bottom});

/// How two pictures differ.
enum PictureLikeness {
  /// Every point is the same.
  same,

  /// All over and too little to see, as after compressing again.
  weak,

  /// In the places of [PictureDiff.boxes].
  changed,
}

/// Where a picture differs from what it was (task 457). Both lie with their
/// upper left corners together; that something moved is not looked for.
///
/// Compared by the means of squares, not by points: a JPEG or a WebP saved
/// again moves the points about each letter by more than an edit does, and
/// leaves the means. The measures are in
/// `docs/records/2026-12-23-picture-diff-design.md`.
final class PictureDiff {
  const PictureDiff._(this.likeness, [this.boxes = const []]);

  factory PictureDiff.of(PicturePoints old, PicturePoints now) =>
      _compare(old, now);

  final PictureLikeness likeness;

  /// The places that differ, not empty for [PictureLikeness.changed] alone.
  /// They may lie one over another.
  final List<PictureBox> boxes;

  /// The side of a square, in points.
  static const square = 8;

  /// Over this sum over the channels, the means of a square differ.
  static const meanStep = 20;

  /// Two points of a square further apart than this sum over the channels
  /// make it differ whatever its means: a line moved within it.
  static const pointStep = 240;

  /// The most points of the two pictures' common ground that are compared.
  static const largest = 40 * 1000 * 1000;

  /// Whether the two are small enough to compare.
  static bool takes(
    ({int width, int height}) old,
    ({int width, int height}) now,
  ) =>
      math.max(old.width, now.width) * math.max(old.height, now.height) <=
      largest;
}

/// [PictureDiff.of] in an isolate: a screenshot takes it several frames.
Future<PictureDiff> pictureDiffAway(PicturePoints old, PicturePoints now) {
  final sent = TransferableTypedData.fromList([old.bytes]);
  final sentNow = TransferableTypedData.fromList([now.bytes]);
  return _away((sent, old.width, old.height), (sentNow, now.width, now.height));
}

typedef _Sent = (TransferableTypedData, int width, int height);

// Apart, for the isolate to take with it what it names and no more.
Future<PictureDiff> _away(_Sent old, _Sent now) =>
    Isolate.run(() => PictureDiff.of(_taken(old), _taken(now)));

PicturePoints _taken(_Sent sent) => (
  bytes: sent.$1.materialize().asUint8List(),
  width: sent.$2,
  height: sent.$3,
);

const _side = PictureDiff.square;

PictureDiff _compare(PicturePoints old, PicturePoints now) {
  final width = math.min(old.width, now.width);
  final height = math.min(old.height, now.height);
  final columns = (width + _side - 1) ~/ _side;
  final rows = (height + _side - 1) ~/ _side;
  final marked = Uint8List(columns * rows);
  final touched = Uint8List(columns * rows);
  var marks = 0, touches = 0;

  final a = old.bytes, b = now.bytes;
  // Of each square in a row of them: the sums over its points by channel,
  // and how many of its points are far apart.
  final sums = Int32List(columns * 4), far = Uint8List(columns);
  for (var row = 0; row < rows; row++) {
    sums.fillRange(0, sums.length, 0);
    far.fillRange(0, far.length, 0);
    final bottom = math.min((row + 1) * _side, height);
    for (var y = row * _side; y < bottom; y++) {
      var i = y * old.width * 4, j = y * now.width * 4;
      for (var x = 0; x < width; x++, i += 4, j += 4) {
        final red = a[i] - b[j];
        final green = a[i + 1] - b[j + 1];
        final blue = a[i + 2] - b[j + 2];
        final alpha = a[i + 3] - b[j + 3];
        if (red | green | blue | alpha == 0) continue;
        final column = x ~/ _side;
        final at = column * 4;
        sums[at] += red;
        sums[at + 1] += green;
        sums[at + 2] += blue;
        sums[at + 3] += alpha;
        if (red.abs() + green.abs() + blue.abs() + alpha.abs() >
            PictureDiff.pointStep) {
          far[column]++;
        }
        touched[row * columns + column] = 1;
      }
    }
    for (var column = 0; column < columns; column++) {
      final place = row * columns + column;
      if (touched[place] == 0) continue;
      touches++;
      final at = column * 4;
      final apart =
          sums[at].abs() +
          sums[at + 1].abs() +
          sums[at + 2].abs() +
          sums[at + 3].abs();
      final points =
          (math.min((column + 1) * _side, width) - column * _side) *
          (bottom - row * _side);
      if (far[column] >= 2 || apart > PictureDiff.meanStep * points) {
        marked[place] = 1;
        marks++;
      }
    }
  }

  // What only one of them has. Beside each other and never one box: about a
  // picture grown both ways that would be a frame of all of it.
  final strips = <PictureBox>[
    if (old.width != now.width)
      (
        left: width,
        top: 0,
        right: math.max(old.width, now.width),
        bottom: old.width > now.width ? old.height : now.height,
      ),
    if (old.height != now.height)
      (
        left: 0,
        top: height,
        right: width,
        bottom: math.max(old.height, now.height),
      ),
  ];
  if (touches == 0 && strips.isEmpty) {
    return const PictureDiff._(PictureLikeness.same);
  }
  // An edit of a few points, or a small picture: not a compression, which
  // leaves its trace all over.
  final few = marks == 0 && touches <= math.max(16, marked.length ~/ 100);
  final boxes = [
    for (final box in _boxes(few ? touched : marked, columns, rows))
      (
        left: box.left * _side,
        top: box.top * _side,
        right: math.min(box.right * _side, width),
        bottom: math.min(box.bottom * _side, height),
      ),
    ...strips,
  ];
  return boxes.isEmpty
      ? const PictureDiff._(PictureLikeness.weak)
      : PictureDiff._(PictureLikeness.changed, boxes);
}

/// The boxes, in squares, about the groups of [marked] ones: no more than
/// two clear squares stand between neighbours of a group. Clears [marked].
List<PictureBox> _boxes(Uint8List marked, int columns, int rows) {
  const reach = 3;
  final boxes = <PictureBox>[];
  for (var start = 0; start < marked.length; start++) {
    if (marked[start] == 0) continue;
    marked[start] = 0;
    final group = [start];
    for (var next = 0; next < group.length; next++) {
      final row = group[next] ~/ columns, column = group[next] % columns;
      final right = math.min(column + reach, columns - 1);
      final below = math.min(row + reach, rows - 1);
      for (var y = math.max(row - reach, 0); y <= below; y++) {
        for (var x = math.max(column - reach, 0); x <= right; x++) {
          final place = y * columns + x;
          if (marked[place] == 0) continue;
          marked[place] = 0;
          group.add(place);
        }
      }
    }
    _frame(group, columns, boxes);
  }
  return boxes;
}

/// Adds the box about [group] to [boxes], or those about its halves while
/// most of it would be clear: a ring is framed along itself.
void _frame(List<int> group, int columns, List<PictureBox> boxes) {
  var left = columns, top = group.first ~/ columns, right = 0, bottom = 0;
  for (final place in group) {
    final row = place ~/ columns, column = place % columns;
    left = math.min(left, column);
    right = math.max(right, column + 1);
    top = math.min(top, row);
    bottom = math.max(bottom, row + 1);
  }
  final width = right - left, height = bottom - top;
  if (group.length * 4 >= width * height || math.max(width, height) <= _side) {
    boxes.add((left: left, top: top, right: right, bottom: bottom));
    return;
  }
  final across = width >= height;
  final middle = across ? left + width ~/ 2 : top + height ~/ 2;
  final first = <int>[], second = <int>[];
  for (final place in group) {
    final at = across ? place % columns : place ~/ columns;
    (at < middle ? first : second).add(place);
  }
  // Neither is empty: the box is no wider than what it is about.
  _frame(first, columns, boxes);
  _frame(second, columns, boxes);
}
