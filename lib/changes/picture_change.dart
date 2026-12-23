import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../console/console_palette.dart';
import '../l10n/app_localizations.dart';
import '../panel/compact_block.dart';
import '../window/image_file_view.dart';
import 'task_changes_book.dart' show ChangedPicture;

/// A picture before a part of a task's work and after it, beside each other,
/// or one over the other where the place is narrow (the owner at the trial of
/// task 452: «хотелось бы видеть дифф картинок»); a new picture or a deleted
/// one alone.
///
/// Both are drawn at one scale, the whole of each seen and neither larger
/// than it is: a picture made larger looks larger. A pinch and a drag over
/// either move both, so that one place of them is compared.
class PictureChangeView extends StatefulWidget {
  const PictureChangeView({super.key, required this.picture});

  final ChangedPicture picture;

  @override
  State<PictureChangeView> createState() => _PictureChangeViewState();
}

typedef _Size = ({int width, int height});

class _PictureChangeViewState extends State<PictureChangeView> {
  final _zoom = TransformationController();

  /// The sizes the pictures say, null for one no codec takes; not there till
  /// they are read.
  ({_Size? old, _Size? now})? _sizes;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
  }

  @override
  void didUpdateWidget(PictureChangeView old) {
    super.didUpdateWidget(old);
    if (old.picture != widget.picture) unawaited(_measure());
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _measure() async {
    final picture = widget.picture;
    Future<_Size?> of(Uint8List? bytes) async =>
        bytes == null ? null : pictureSizeOf(bytes);
    final (old, now) = await (of(picture.old), of(picture.now)).wait;
    if (!mounted || picture != widget.picture) return;
    setState(() => _sizes = (old: old, now: now));
  }

  /// The room a caption takes over its picture.
  static const _caption = 24.0;
  static const _gap = 12.0;

  /// From how wide the two stand beside each other.
  static const _besideFrom = 480.0;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final sizes = _sizes;
    return ColoredBox(
      color: consoleTheme(theme.brightness).background,
      child: sizes == null
          ? const SizedBox.expand()
          : Padding(
              padding: const EdgeInsets.fromLTRB(_gap, 4, _gap, _gap),
              child: LayoutBuilder(
                builder: (context, constraints) => _both(
                  words,
                  theme,
                  sizes,
                  constraints.biggest,
                  MediaQuery.devicePixelRatioOf(context),
                ),
              ),
            ),
    );
  }

  Widget _both(
    AppLocalizations words,
    ThemeData theme,
    ({_Size? old, _Size? now}) sizes,
    Size room,
    double ratio,
  ) {
    final (:old, :now) = widget.picture;
    final two = old != null && now != null;
    final beside = room.width >= _besideFrom;
    final pane = Size(
      two && beside ? (room.width - _gap) / 2 : room.width,
      math.max(
        0,
        (two && !beside ? (room.height - _gap) / 2 : room.height) - _caption,
      ),
    );
    // A pixel of the picture is a pixel of the screen at 1.
    var scale = 1.0;
    for (final size in [sizes.old, sizes.now].nonNulls) {
      if (size.width == 0 || size.height == 0) continue;
      scale = [
        scale,
        pane.width * ratio / size.width,
        pane.height * ratio / size.height,
      ].reduce(math.min);
    }

    Widget side(String name, Uint8List bytes, _Size? size, {String? called}) =>
        Column(
          key: ValueKey('changes-picture-$name'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _caption,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  [
                    ?called,
                    if (size != null) '${size.width} × ${size.height}',
                    formatBytes(words, bytes.length),
                  ].join(' · '),
                  style: quietIn(theme, theme.textTheme.bodySmall, null),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            SizedBox(
              height: pane.height,
              child: size == null
                  ? Center(
                      child: Text(
                        words.imageNotShown,
                        textAlign: TextAlign.center,
                        style: quietIn(theme, theme.textTheme.bodySmall, null),
                      ),
                    )
                  : InteractiveViewer(
                      transformationController: _zoom,
                      minScale: ImageFileView.minScale,
                      maxScale: ImageFileView.maxScale,
                      boundaryMargin: const EdgeInsets.all(double.infinity),
                      child: SizedBox.fromSize(
                        size: pane,
                        child: Center(
                          child: CustomPaint(
                            painter: PictureCheckerboard(theme.brightness),
                            child: Image.memory(
                              bytes,
                              width: size.width / ratio * scale,
                              height: size.height / ratio * scale,
                              fit: BoxFit.fill,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        );

    final sides = [
      if (old != null)
        side(
          'old',
          old,
          sizes.old,
          called: two ? words.changesPictureBefore : null,
        ),
      if (now != null)
        side(
          'now',
          now,
          sizes.now,
          called: two ? words.changesPictureAfter : null,
        ),
    ];
    if (sides.length < 2) return sides.firstOrNull ?? const SizedBox.shrink();
    return beside
        ? Row(
            children: [
              Expanded(child: sides.first),
              const SizedBox(width: _gap),
              Expanded(child: sides.last),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              sides.first,
              const SizedBox(height: _gap),
              sides.last,
            ],
          );
  }
}
