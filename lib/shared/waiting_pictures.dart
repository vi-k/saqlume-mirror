import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../panel/blocks/agent_marks.dart';
import '../tracker/tracker_feed.dart' show TrackerPictureSizes;
import '../tracker/tracker_grid.dart';
import 'app_buttons.dart' show PlainPress;

/// A picture waiting over a field: its file, the name shown where it does
/// not read, and what its × does.
typedef WaitingPicture = ({String path, String name, VoidCallback onRemove});

/// A × in two cells of [grid], its sign in the middle of the first.
Widget gridCross(
  TrackerGrid grid, {
  required Key key,
  required String tooltip,
  required Color colour,
  required VoidCallback onTap,
}) => Tooltip(
  message: tooltip,
  child: PlainPress(
    key: key,
    // What its callers hand it is told by them.
    act: null,
    onPressed: onTap,
    child: SizedBox(
      width: grid.across(2),
      height: grid.cell.height,
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: grid.cell.width,
          child: Center(
            child: AgentMark(
              AgentSign.cross,
              size: grid.cell.width,
              color: colour,
            ),
          ),
        ),
      ),
    ),
  ),
);

/// The pictures waiting over a field to go with it, as thumbnails on
/// [grid], each with its × in the cells after it: the comment of a task
/// and History's own prompt show them alike (task 282). The groups stand
/// one under another, keyed `<prefix>-<group>`, a picture
/// `<prefix>-<group>-<n>` and its × `<prefix>-<group>-remove-<n>`; the
/// whole `<prefix>-thumbs`.
///
/// However many wait, they scroll in two rows and a half and in [rows] of
/// the grid at most: 64 of them pushed the feed away and past the tab's
/// bottom. A picture added goes at the end, and they scroll down to it
/// («при вставке картинок поле с картинками сейчас не скроллится вниз»,
/// the owner's word of 2026-11-20).
final class WaitingPictures extends StatefulWidget {
  const WaitingPictures({
    super.key,
    required this.grid,
    required this.prefix,
    required this.groups,
    required this.sizes,
    required this.removeTip,
    required this.colour,
    required this.quiet,
    this.rows = thumbsRows,
  });

  /// How many rows of the grid a thumbnail stands high, half as wide again
  /// to a cell.
  static const thumbRows = 5;

  /// How high the thumbnails stand at most before they scroll: two and a
  /// half, with the lines between.
  static const thumbsRows = 15;

  /// A thumbnail on [grid]: see [thumbRows].
  static Size thumbOf(TrackerGrid grid) => Size(
    grid.across((grid.down(thumbRows) * 1.5 / grid.cell.width).round()),
    grid.down(thumbRows),
  );

  final TrackerGrid grid;
  final String prefix;
  final List<(String, List<WaitingPicture>)> groups;
  final TrackerPictureSizes sizes;
  final String removeTip;

  /// The ×'s colour.
  final Color colour;

  /// The name of a picture that does not read.
  final TextStyle quiet;

  /// Rows of the grid the thumbnails stand in at most: fewer than
  /// [thumbsRows] in a low tab, where fifteen pushed the field's three past
  /// its bottom.
  final int rows;

  @override
  State<WaitingPictures> createState() => _WaitingPicturesState();
}

final class _WaitingPicturesState extends State<WaitingPictures> {
  final _scroll = ScrollController();

  int get _count =>
      widget.groups.fold(0, (count, group) => count + group.$2.length);

  @override
  void initState() {
    super.initState();
    // The first pictures pasted, or a draft's shown anew: the last of them
    // in sight.
    _toTheLast();
  }

  @override
  void didUpdateWidget(WaitingPictures old) {
    super.didUpdateWidget(old);
    final was = old.groups.fold(0, (count, group) => count + group.$2.length);
    if (_count > was) _toTheLast();
  }

  void _toTheLast() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final grid = widget.grid;
    final thumb = WaitingPictures.thumbOf(grid);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final prefix = widget.prefix;

    Widget waiting(String group, int index, WaitingPicture picture) {
      final at = widget.sizes.decodeAt(picture.path, thumb, ratio);
      return Row(
        key: ValueKey('$prefix-$group-$index'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: thumb.width,
            height: thumb.height,
            child: Image.file(
              File(picture.path),
              cacheWidth: at?.width,
              cacheHeight: at?.height,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stack) => Text(
                picture.name,
                style: widget.quiet,
                strutStyle: grid.strut,
              ),
            ),
          ),
          gridCross(
            grid,
            key: ValueKey('$prefix-$group-remove-$index'),
            tooltip: widget.removeTip,
            colour: widget.colour,
            onTap: acted(
              const Act(OwnerAction.pictureAttach, on: false),
              picture.onRemove,
            )!,
          ),
        ],
      );
    }

    return ConstrainedBox(
      key: ValueKey('$prefix-thumbs'),
      constraints: BoxConstraints(
        maxHeight: grid.down(math.max(0, widget.rows)),
      ),
      child: Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (group, pictures) in widget.groups)
                if (pictures.isNotEmpty)
                  // A cell apart across and a line down, a blank line under
                  // them.
                  Padding(
                    padding: EdgeInsets.only(bottom: grid.cell.height),
                    child: Wrap(
                      key: ValueKey('$prefix-$group'),
                      spacing: grid.cell.width,
                      runSpacing: grid.cell.height,
                      children: [
                        for (final (index, picture) in pictures.indexed)
                          waiting(group, index, picture),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What is said under the pictures waiting of those not taken: too large,
/// with «Make it smaller» while there is something to make smaller
/// ([onShrink]); too many; not written. Keyed `<prefix>-image-too-large`,
/// `<prefix>-image-shrink`, `<prefix>-image-too-many` and
/// `<prefix>-image-unwritten`; the comment of a task and History's own
/// prompt say them alike (task 282).
final class PictureRefusals extends StatelessWidget {
  const PictureRefusals({
    super.key,
    required this.grid,
    required this.prefix,
    required this.error,
    required this.quiet,
    required this.accent,
    this.tooLarge,
    this.shrink,
    this.onShrink,
    this.shrinking = false,
    this.tooMany,
    this.unwritten,
  });

  final TrackerGrid grid;
  final String prefix;
  final TextStyle error;
  final TextStyle quiet;

  /// «Make it smaller»'s colour while it can be pressed.
  final Color accent;

  /// What is said of a picture too large; nothing with none.
  final String? tooLarge;

  /// «Make it smaller», beside [tooLarge] while [onShrink] is not null.
  final String? shrink;
  final VoidCallback? onShrink;

  /// Whether the pictures are being made smaller: «Make it smaller» stands
  /// quiet and takes no press.
  final bool shrinking;

  /// What is said of pictures past what the field takes; nothing with
  /// none.
  final String? tooMany;

  /// What is said of a picture the disk refused; nothing with none.
  final String? unwritten;

  @override
  Widget build(BuildContext context) {
    final tooLarge = this.tooLarge;
    final tooMany = this.tooMany;
    final unwritten = this.unwritten;
    final shrink = this.shrink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (tooLarge != null)
          Wrap(
            spacing: grid.cell.width,
            children: [
              Text(
                tooLarge,
                key: ValueKey('$prefix-image-too-large'),
                style: error,
                strutStyle: grid.strut,
              ),
              if (shrink != null && onShrink != null)
                MouseRegion(
                  cursor: shrinking
                      ? MouseCursor.defer
                      : SystemMouseCursors.click,
                  child: GestureDetector(
                    key: ValueKey('$prefix-image-shrink'),
                    onTap: acted(
                      const Act(OwnerAction.pictureAttach, what: ActOf.smaller),
                      shrinking ? null : onShrink,
                    ),
                    child: Text(
                      shrink,
                      style: grid.text.copyWith(
                        color: shrinking ? quiet.color : accent,
                        decoration: TextDecoration.underline,
                      ),
                      strutStyle: grid.strut,
                    ),
                  ),
                ),
            ],
          ),
        if (tooMany != null)
          Text(
            tooMany,
            key: ValueKey('$prefix-image-too-many'),
            style: error,
            strutStyle: grid.strut,
          ),
        if (unwritten != null)
          Text(
            unwritten,
            key: ValueKey('$prefix-image-unwritten'),
            style: error,
            strutStyle: grid.strut,
          ),
      ],
    );
  }
}
