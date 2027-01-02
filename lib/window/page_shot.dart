import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Rect, Size;

import 'page_marks_script.dart';

/// A picture of a place of a page: a PNG and where the place is on it, in
/// its pixels.
typedef PageShot = ({Uint8List png, Rect place});

/// What a shot asks of the page's side.
typedef PageShotSide = ({
  void Function(String script) run,
  Future<ui.Image?> Function() shoot,
  Stream<PageMarksSaid> said,
});

/// How much of the page is seen around the place, in its points, and the
/// least a picture of it is.
const _around = 160.0;
const _least = Size(480, 320);

/// How far a frame stands off its element, as on the page (`out` in the
/// page's script).
const _off = 3.0;

/// A picture of the chosen element of a page with what is around it, none of
/// the frames over it; null where none came out.
///
/// No side of a page says which of its frames a picture shows, so the page
/// says it on the picture itself ([pageStampScript]): a stamp of squares,
/// another each time, is looked for, the page takes the stamp and the frames
/// off at once, and the first picture without the stamp is the one. [tries]
/// pictures at most for each, [apart] from each other.
Future<PageShot?> shootPage(
  PageShotSide side, {
  int tries = 15,
  Duration apart = const Duration(milliseconds: 40),
  Duration answer = const Duration(seconds: 2),
  math.Random? random,
}) async {
  final chance = random ?? math.Random.secure();
  final id = chance.nextInt(1 << 32).toRadixString(16);
  // As many of each: no page of one colour, nor of two halves, has them.
  final squares = [for (var i = 0; i < pageStampSquares; i++) i.isEven]
    ..shuffle(chance);

  Future<T?> hear<T extends PageMarksSaid>(
    String script,
    bool Function(T said) mine,
  ) async {
    final heard = side.said
        .where((said) => said is T && mine(said))
        .cast<T?>()
        .first
        .timeout(answer, onTimeout: () => null)
        .onError((_, _) => null);
    side.run(script);
    return heard;
  }

  /// The first picture that has the stamp, or has it no more; [view] is the
  /// page's size, where it is known.
  Future<ui.Image?> picture({required bool stamped, Size? view}) async {
    for (var tried = 0; tried < tries; tried++) {
      if (tried > 0) await Future<void>.delayed(apart);
      final image = await side.shoot();
      if (image == null) continue;
      if (await _hasStamp(image, squares, view) == stamped) return image;
      image.dispose();
    }
    return null;
  }

  try {
    if (await hear<PageMarksStamped>(
          pageStampScript(id, squares),
          (said) => said.id == id,
        ) ==
        null) {
      return null;
    }
    final before = await picture(stamped: true);
    if (before == null) return null;
    final size = (before.width, before.height);
    before.dispose();
    final hidden = await hear<PageMarksHidden>(
      pageHideScript(id),
      (said) => said.id == id,
    );
    final place = hidden?.place;
    if (place == null) return null;
    final image = await picture(stamped: false, view: place.view);
    if (image == null) return null;
    try {
      // A window made another size meanwhile: the place is not there.
      return (image.width, image.height) == size
          ? await _cut(image, place)
          : null;
    } finally {
      image.dispose();
    }
  } finally {
    side.run(pageShowScript(id));
  }
}

/// Whether [image] has [squares] in its upper left corner, at any of the
/// scales a page is shown at; at the one [view] gives, where it is known.
Future<bool> _hasStamp(ui.Image image, List<bool> squares, Size? view) async {
  final scales = view == null
      ? [for (var scale = 0.5; scale <= 5; scale += 0.125) scale]
      : [image.width / view.width];
  final row = Size(
    math.min(image.width / 1, pageStampSquare * squares.length * scales.last),
    math.min(image.height / 1, pageStampSquare * scales.last),
  );
  final (:data, :width, :height) = await _pixels(image, Offset.zero & row);
  bool isWhite(double x, double y) {
    final row = math.min(y.floor(), height - 1);
    final column = math.min(x.floor(), width - 1);
    final at = (row * width + column) * 4;
    return data.getUint8(at) + data.getUint8(at + 1) + data.getUint8(at + 2) >
        382;
  }

  return scales.any(
    (scale) =>
        pageStampSquare * squares.length * scale <= image.width &&
        squares.indexed.every(
          (square) =>
              isWhite(
                (square.$1 + 0.5) * pageStampSquare * scale,
                pageStampSquare / 2 * scale,
              ) ==
              square.$2,
        ),
  );
}

/// The part [of] of [image], as it is, with no pixel between two.
Future<({ByteData data, int width, int height})> _pixels(
  ui.Image image,
  Rect of,
) async {
  final cut = await _part(image, of);
  try {
    final data = await cut.toByteData();
    return (data: data!, width: cut.width, height: cut.height);
  } finally {
    cut.dispose();
  }
}

Future<ui.Image> _part(ui.Image image, Rect of) async {
  final width = math.max(1, of.width.round());
  final height = math.max(1, of.height.round());
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
      .drawImage(image, -of.topLeft, ui.Paint()..blendMode = ui.BlendMode.src);
  final recorded = recorder.endRecording();
  try {
    return await recorded.toImage(width, height);
  } finally {
    recorded.dispose();
  }
}

Future<PageShot?> _cut(ui.Image image, PagePlace place) async {
  final scale = image.width / place.view.width;
  final view = Offset.zero & place.view;
  final framed = place.rect.inflate(_off).intersect(view);
  final part = shotAround(framed, place.view);
  // On whole pixels: nothing of the picture is drawn between two.
  final cut = Rect.fromLTRB(
    (part.left * scale).floorToDouble(),
    (part.top * scale).floorToDouble(),
    math.min(image.width / 1, (part.right * scale).ceilToDouble()),
    math.min(image.height / 1, (part.bottom * scale).ceilToDouble()),
  );
  if (cut.width < 1 || cut.height < 1) return null;
  final shot = await _part(image, cut);
  try {
    final png = await shot.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) return null;
    return (
      png: png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      place: Rect.fromLTRB(
        framed.left * scale,
        framed.top * scale,
        framed.right * scale,
        framed.bottom * scale,
      ).shift(-cut.topLeft),
    );
  } finally {
    shot.dispose();
  }
}

/// What a picture of [place] shows of a [view]: the place and [_around] it,
/// [_least] at the least, and nothing past the view.
Rect shotAround(Rect place, Size view) {
  (double, double) along(double from, double to, double least, double room) {
    var start = from - _around, end = to + _around;
    final short = least - (end - start);
    if (short > 0) {
      start -= short / 2;
      end += short / 2;
    }
    if (start < 0) {
      end -= start;
      start = 0;
    }
    if (end > room) {
      start = math.max(0, start - (end - room));
      end = room;
    }
    return (start, end);
  }

  final (left, right) = along(
    place.left,
    place.right,
    _least.width,
    view.width,
  );
  final (top, bottom) = along(
    place.top,
    place.bottom,
    _least.height,
    view.height,
  );
  return Rect.fromLTRB(left, top, right, bottom);
}
