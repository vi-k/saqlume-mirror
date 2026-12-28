import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'md_pictures.dart';

/// Where the pictures of one node stand on the blank lines kept for them
/// (task 517): side by side, a cell apart, their tops in line, while the
/// width lasts, and the rest in rows under them. A quarter of a line is left
/// clear over a row and at least as much under it, and a row takes whole
/// lines.
@immutable
final class MdPictureBoxes {
  const MdPictureBoxes._(this.rows, this.width, this.places);

  /// [files] in order, none for one not to be shown, laid out in [width]
  /// points on lines of [cell], on a view [height] points high of a screen of
  /// [ratio] pixels a point. Each stands
  /// at its own size, smaller when it is wider than [width] or taller than
  /// the view less four lines: a tall one is seen whole with words around
  /// it. None is drawn larger than it is.
  factory MdPictureBoxes.of(
    List<MdPictureFile?> files, {
    required double width,
    required double height,
    required Size cell,
    required double ratio,
  }) {
    // On whole pixels: one at its own size is sharp only there.
    double whole(double at) => (at * ratio).roundToDouble() / ratio;
    final line = cell.height;
    final tallest = math.max(height - 4 * line, 2 * line);
    final clear = (line / 4).roundToDouble();
    final places = List<Rect?>.filled(files.length, null);
    var x = 0.0, row = 0, high = 0;
    for (final (index, file) in files.indexed) {
      if (file == null) continue;
      final own = file.sizeOn(ratio);
      final scale = math.min(
        1,
        math.min(width / own.width, tallest / own.height),
      );
      // A hair's breadth is a point still.
      final size = Size(
        math.max(1, own.width * scale),
        math.max(1, own.height * scale),
      );
      if (x > 0 && x + size.width > width + 0.01) {
        row += high;
        x = 0;
        high = 0;
      }
      places[index] = Offset(whole(x), whole(row * line + clear)) & size;
      x += size.width + cell.width;
      high = math.max(high, ((size.height + 2 * clear) / line - 1e-6).ceil());
    }
    return MdPictureBoxes._(row + high, width, places);
  }

  /// How many lines they take.
  final int rows;
  final double width;

  /// The place of each, from the left of the node's text and the top of its
  /// first line; none for one not shown.
  final List<Rect?> places;

  /// The picture at [at], by its number.
  int? hit(Offset at) {
    final index = places.indexWhere((place) => place?.contains(at) ?? false);
    return index < 0 ? null : index;
  }
}

/// Some of a text's rows of pictures, both ends taken in, 0 for the first.
typedef MdPictureRange = ({int first, int last});

/// The pictures of a node, drawn in their [boxes].
class MdPictureRow extends StatelessWidget {
  const MdPictureRow({
    super.key,
    required this.files,
    required this.captions,
    required this.boxes,
    required this.line,
    required this.number,
    required this.seen,
    required this.onSpoiled,
  });

  final List<MdPictureFile?> files;

  /// What each is said to show, for a screen reader.
  final List<String> captions;
  final MdPictureBoxes boxes;

  /// A line's height.
  final double line;

  /// Which of the text's rows of pictures this is, and which are in sight:
  /// a GIF moves only there.
  final int number;
  final ValueListenable<MdPictureRange?> seen;

  /// Told of one that does not decode.
  final ValueChanged<MdPictureFile> onSpoiled;

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return SizedBox(
      width: boxes.width,
      height: boxes.rows * line,
      child: ValueListenableBuilder(
        valueListenable: seen,
        builder: (context, seen, child) => TickerMode(
          enabled: seen != null && seen.first <= number && number <= seen.last,
          child: child!,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (final (index, file) in files.indexed)
              if ((file, boxes.places[index]) case (final file?, final place?))
                Positioned.fromRect(
                  // Another file in its place starts anew; this one written
                  // over stays till the new one is read.
                  key: ValueKey((index, file.path)),
                  rect: place,
                  child: Semantics(
                    image: true,
                    label: captions[index],
                    child: ExcludeSemantics(
                      child: _picture(file, place.size, ratio),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _picture(MdPictureFile file, Size size, double ratio) {
    Widget spoiled(BuildContext _, Object _, StackTrace? _) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onSpoiled(file));
      return const SizedBox.shrink();
    }

    if (file.isSvg) {
      return SvgPicture(
        MdPictureSvg.of(file),
        width: size.width,
        height: size.height,
        fit: BoxFit.fill,
        errorBuilder: spoiled,
      );
    }
    final across = (size.width * ratio).ceil();
    return Image(
      image: MdPictureImage(
        file,
        across: across < file.size.width * file.scale ? across : null,
      ),
      width: size.width,
      height: size.height,
      fit: BoxFit.fill,
      gaplessPlayback: true,
      errorBuilder: spoiled,
    );
  }
}
