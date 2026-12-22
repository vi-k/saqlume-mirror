/// The pictures of an entry of a page on a grid of cells: a task's feed has
/// them in the room at its entry's top (`TrackerFeed`), and so has the
/// Conversation at its prompt (task 405): «картинка, отправленная
/// с сообщением, стоит в Беседе у этого сообщения так же, как в ленте
/// задачи». One alone stands in whole cells, more as tiles a point apart.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../console/console_font.dart';
import '../console/console_palette.dart';
import '../tracker/tracker_feed.dart' show TrackerPictureSizes;
import '../tracker/tracker_grid.dart';
import '../tracker/tracker_mosaic.dart';

/// How the pictures of an entry are laid out on a page of [cell]s, at most
/// [tallest] lines high: their sizes read once, their mosaics kept.
final class EntryPictureLayout {
  EntryPictureLayout(this.sizes);

  /// Where the sizes are read: its page's, which may change.
  TrackerPictureSizes sizes;

  /// The widest pictures stand, in points; and the gap between tiles.
  static const mosaicWidth = 600.0;
  static const tileGap = 1.0;

  /// The tallest they stand, in points, on a page as high as the view
  /// less four lines.
  static const mosaicHeight = 480.0;

  /// How many lines high pictures stand on a view [height] points high of
  /// lines [cell] high.
  static int tallestIn(double height, Size cell) {
    final tallest = math.min(
      mosaicHeight,
      math.max(height - 4 * cell.height, 2 * cell.height),
    );
    return math.max(1, (tallest / cell.height + 1e-6).floor());
  }

  Size cell = Size.zero;
  int tallest = 1;

  final _mosaics = <String, TrackerMosaic>{};

  TrackerMosaic mosaicOf(List<String> paths, double room, double widest) {
    final key =
        '${room.toStringAsFixed(1)} ${widest.toStringAsFixed(1)} $tallest '
        '${cell.height}\n${paths.join('\n')}';
    if (_mosaics[key] case final laid?) return laid;
    if (_mosaics.length > 200) _mosaics.clear();
    final points = [for (final path in paths) sizes.pointsOf(path)];
    final laid = trackerMosaic(
      points,
      width: room,
      widest: widest,
      height: tallest * cell.height,
      gap: tileGap,
    );
    // A picture whose size does not read yet is laid out again later.
    if (!points.contains(null)) _mosaics[key] = laid;
    return laid;
  }

  int cellsAcross(double width) =>
      math.max(1, (width / cell.width + 1e-6).floor());

  /// How many lines the pictures at [paths] stand in, [columns] wide.
  int rowsOf(List<String> paths, int columns) {
    final widest = columns * cell.width;
    final room = math.min(mosaicWidth, widest);
    if (paths.length == 1) {
      final points = sizes.pointsOf(paths.single);
      // One whose size does not read stands as its name, on a line.
      if (points == null || points.isEmpty) return 1;
      return trackerPictureCells(
        points,
        columns: cellsAcross(room),
        rows: tallest,
        cell: cell,
      ).rows;
    }
    final tiles = trackerMosaicOnGrid(
      mosaicOf(paths, room, widest),
      cell: cell,
      columns: columns,
      rows: tallest,
      gap: tileGap,
    );
    return math.max(1, tiles.down);
  }
}

/// The pictures at [paths], named [names], [columns] wide as [layout] lays
/// them out. A click opens one ([onOpen]). [pressed] wraps each picture as
/// its page wants, the feed with its × under the pointer, and [named] one
/// whose size does not read, standing as its name. Keys are
/// `$keys-image-$id-$name`, `$keys-tile-$id-$name` and `$keys-mosaic-$id`;
/// a name sent again, one picture pasted thrice, is `$name#2` the second
/// time.
class EntryPictures extends StatelessWidget {
  const EntryPictures({
    super.key,
    required this.paths,
    required this.names,
    required this.columns,
    required this.layout,
    required this.keys,
    required this.id,
    this.onOpen,
    this.pressed,
    this.named,
  });

  final List<String> paths;
  final List<String> names;
  final int columns;
  final EntryPictureLayout layout;
  final String keys;
  final Object id;
  final void Function(String path)? onOpen;
  final Widget Function(Widget opened, int at)? pressed;
  final Widget Function(Widget opened, int at)? named;

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final scheme = Theme.of(context).colorScheme;
    final style = ConsoleFont.of(
      context,
    ).toTextStyle(color: consoleTheme(Theme.of(context).brightness).foreground);
    final cell = layout.cell;
    final sizes = layout.sizes;
    final widest = columns * cell.width;
    final room = math.min(EntryPictureLayout.mosaicWidth, widest);
    final seen = <String, int>{};
    final keyed = [
      for (final name in names)
        switch (seen.update(name, (times) => times + 1, ifAbsent: () => 1)) {
          1 => name,
          final times => '$name#$times',
        },
    ];

    Widget opened(Widget picture, int at) => MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => onOpen?.call(paths[at]),
        child: picture,
      ),
    );

    Widget press(Widget picture, int at) =>
        pressed?.call(opened(picture, at), at) ?? opened(picture, at);

    Widget missing(String name, Size? size) => SizedBox.fromSize(
      size: size,
      child: ColoredBox(
        color: size == null
            ? Colors.transparent
            : scheme.surfaceContainerHighest,
        child: Text(name, style: style, maxLines: 1),
      ),
    );

    if (paths.length == 1) {
      final path = paths.single;
      final name = names.single;
      final points = sizes.pointsOf(path);
      // Its size does not read: its name stands in its place.
      if (points == null || points.isEmpty) {
        final picture = opened(missing(name, null), 0);
        return named?.call(picture, 0) ?? picture;
      }
      final cells = trackerPictureCells(
        points,
        columns: layout.cellsAcross(room),
        rows: layout.tallest,
        cell: cell,
      );
      final size = Size(cells.columns * cell.width, cells.rows * cell.height);
      final at = sizes.decodeAt(path, size, ratio, cover: true);
      return press(
        Image.file(
          File(path),
          key: ValueKey('$keys-image-$id-$name'),
          scale: at == null ? sizes.scaleOf(path) : at.width / size.width,
          width: size.width,
          height: size.height,
          cacheWidth: at?.width,
          cacheHeight: at?.height,
          // Filling its cells: their rounding stretches it by less than half
          // a cell either way.
          fit: BoxFit.fill,
          errorBuilder: (context, error, stack) => missing(name, size),
        ),
        0,
      );
    }

    final tiles = trackerMosaicOnGrid(
      layout.mosaicOf(paths, room, widest),
      cell: cell,
      columns: columns,
      rows: layout.tallest,
      gap: EntryPictureLayout.tileGap,
    );
    final last = tiles.rows.length - 1;
    return SizedBox(
      key: ValueKey('$keys-mosaic-$id'),
      width: tiles.across * cell.width,
      height: tiles.down * cell.height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (row, laid) in tiles.rows.indexed)
            Padding(
              padding: EdgeInsets.only(left: laid.indent * cell.width),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, picture) in laid.pictures.indexed)
                    () {
                      final box = Size(
                        laid.across[i] * cell.width,
                        laid.down * cell.height,
                      );
                      final width =
                          box.width -
                          (i < laid.pictures.length - 1
                              ? EntryPictureLayout.tileGap
                              : 0);
                      final height =
                          box.height -
                          (row < last ? EntryPictureLayout.tileGap : 0);
                      final path = paths[picture];
                      final name = names[picture];
                      final key = keyed[picture];
                      final at = sizes.decodeAt(
                        path,
                        Size(width, height),
                        ratio,
                        cover: true,
                      );
                      return SizedBox.fromSize(
                        key: ValueKey('$keys-tile-$id-$key'),
                        size: box,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: press(
                            Image.file(
                              File(path),
                              key: ValueKey('$keys-image-$id-$key'),
                              width: width,
                              height: height,
                              cacheWidth: at?.width,
                              cacheHeight: at?.height,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stack) =>
                                  missing(name, Size(width, height)),
                            ),
                            picture,
                          ),
                        ),
                      );
                    }(),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
