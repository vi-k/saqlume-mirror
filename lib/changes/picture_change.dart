import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../console/console_palette.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart' show panelMenuStyle;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart';
import '../shared/window_measure.dart';
import '../window/image_file_view.dart';
import 'changes_row.dart';
import 'picture_diff.dart';
import 'picture_place.dart';
import 'picture_view.dart';
import 'task_changes_book.dart' show ChangedPicture;

/// A picture before a part of a task's work and after it, in the way [view]
/// says (task 457, `docs/records/2026-12-23-picture-diff-design.md`); a new
/// picture or a deleted one alone. Over it a line with the size and the
/// weight of both, and the words that choose the way.
///
/// Both lie with their upper left corners together at one scale, so that a
/// picture made larger looks larger, and a pinch and a drag move both. What
/// the reader left ([stand]) is kept outside: this view is made anew where
/// the tab folds.
class PictureChangeView extends StatefulWidget {
  const PictureChangeView({
    super.key,
    required this.picture,
    required this.stand,
    required this.view,
    required this.onView,
    required this.onTouched,
    required this.actOf,
    this.compare = pictureDiffAway,
  });

  final ChangedPicture picture;
  final PictureStand stand;
  final PictureView view;
  final ValueChanged<PictureView>? onView;

  /// The reader pressed something of it: the keys are for it now.
  final VoidCallback onTouched;

  /// What a press of [ActOf] is in the journal.
  final Act Function(ActOf what, {ActBy? by}) actOf;

  /// Finds where the two differ, away from the window.
  final Future<PictureDiff> Function(PicturePoints old, PicturePoints now)
  compare;

  @override
  State<PictureChangeView> createState() => _PictureChangeViewState();
}

/// One version of the picture, read.
final class _Side {
  _Side(this.bytes, this.image, {required this.moves});

  final Uint8List bytes;

  /// Its first frame; null where no codec takes it.
  final ui.Image? image;

  /// Whether there are more frames.
  final bool moves;

  Size get size => Size(image!.width.toDouble(), image!.height.toDouble());

  static Future<_Side?> read(Uint8List? bytes) async {
    if (bytes == null) return null;
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      return _Side(bytes, frame.image, moves: codec.frameCount > 1);
    } on Exception {
      return _Side(bytes, null, moves: false);
    } finally {
      codec?.dispose();
    }
  }
}

typedef _Read = ({ChangedPicture of, _Side? old, _Side? now});

class _PictureChangeViewState extends State<PictureChangeView> {
  final _menu = MenuController();

  /// What is drawn; the one before it till a new one is read.
  _Read? _read;

  TransformationController _zoom = TransformationController();
  PictureRoom? _room;
  double _least = ImageFileView.minScale, _most = ImageFileView.maxScale;

  /// The picture whose versions are being compared, and whether that is long
  /// enough to say.
  ChangedPicture? _comparing;
  Timer? _long;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_moved);
    unawaited(_readSides());
  }

  @override
  void didUpdateWidget(PictureChangeView old) {
    super.didUpdateWidget(old);
    if (old.picture != widget.picture) {
      unawaited(_readSides());
    } else if (old.view != widget.view) {
      _compare();
    }
  }

  @override
  void dispose() {
    _long?.cancel();
    _zoom.dispose();
    _letGo(_read);
    super.dispose();
  }

  static void _letGo(_Read? read) {
    read?.old?.image?.dispose();
    read?.now?.image?.dispose();
  }

  Future<void> _readSides() async {
    final picture = widget.picture;
    final (old, now) = await (
      _Side.read(picture.old),
      _Side.read(picture.now),
    ).wait;
    final read = (of: picture, old: old, now: now);
    if (!mounted || picture != widget.picture) return _letGo(read);
    final before = _read;
    // The frame on the screen still draws it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _letGo(before));
    setState(() => _read = read);
    _compare();
  }

  /// Both versions, where both are there to compare.
  (_Side, _Side)? get _two => switch (_read) {
    (of: _, old: final old?, now: final now?)
        when old.image != null && now.image != null =>
      (old, now),
    _ => null,
  };

  static bool _takes(_Side old, _Side now) => PictureDiff.takes(
    (width: old.image!.width, height: old.image!.height),
    (width: now.image!.width, height: now.image!.height),
  );

  PictureDiff? get _diff => switch (widget.stand.found) {
    final found? when found.picture == _read?.of => found.diff,
    _ => null,
  };

  void _compare() {
    final two = _two;
    if (widget.view != PictureView.diff || two == null) return;
    final picture = _read!.of;
    if (_diff != null || _comparing == picture || !_takes(two.$1, two.$2)) {
      return;
    }
    _comparing = picture;
    _slow = false;
    _long?.cancel();
    _long = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _slow = true);
    });
    unawaited(_find(picture, two.$1.image!, two.$2.image!));
  }

  Future<void> _find(ChangedPicture picture, ui.Image old, ui.Image now) async {
    PictureDiff? diff;
    try {
      final (a, b) = await (_points(old), _points(now)).wait;
      if (!mounted || _comparing != picture) return;
      diff = await widget.compare(a, b);
    } on Object {
      // No room for the points: the picture is shown with nothing outlined.
    }
    if (!mounted || _comparing != picture) return;
    _long?.cancel();
    setState(() {
      _slow = false;
      if (diff == null) return;
      _comparing = null;
      widget.stand.found = (picture: picture, diff: diff);
    });
  }

  static Future<PicturePoints> _points(ui.Image image) async {
    // Its own hold on it: the view may let go of the picture meanwhile.
    final held = image.clone();
    try {
      final data = await held.toByteData();
      return (
        bytes: data!.buffer.asUint8List(),
        width: held.width,
        height: held.height,
      );
    } finally {
      held.dispose();
    }
  }

  void _moved() => widget.stand.place = _room?.placeOf(_zoom.value);

  /// Shows in [room] what the reader looked at in the one before it.
  void _settle(PictureRoom room) {
    if (room == _room) return;
    _room = room;
    final before = _zoom..removeListener(_moved);
    WidgetsBinding.instance.addPostFrameCallback((_) => before.dispose());
    final matrix = room.matrixOf(widget.stand.place);
    // A new one, as this is within a build, where the old may tell nobody.
    _zoom = TransformationController(matrix)..addListener(_moved);
    final zoom = matrix.getMaxScaleOnAxis();
    _least = math.min(ImageFileView.minScale, zoom);
    _most = math.max(
      ImageFileView.maxScale /
          math.max(
            room.fit * MediaQuery.devicePixelRatioOf(context),
            double.minPositive,
          ),
      zoom,
    );
  }

  static const _gap = 12.0;

  /// From how wide the two stand beside each other.
  static const _wideFrom = 480.0;

  /// The room the sizes keep beside the words that choose the way; with
  /// less those fold into a menu.
  static const _leastSizes = 120.0;

  /// What stands about a word in the row beyond its own padding.
  static const _wordGap = 2.0;

  double _wordsWidth(AppLocalizations words, TextStyle? style) {
    var width = 0.0;
    for (final view in PictureView.values) {
      final painter = TextPainter(
        text: TextSpan(
          text: words.changesPictureView(view.name),
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      width += painter.width + (ChangesRow.padding + _wordGap) * 2;
      painter.dispose();
    }
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Listener(
      onPointerDown: (_) => widget.onTouched(),
      // Two fingers on a trackpad move it with no pointer down.
      onPointerPanZoomStart: (_) => widget.onTouched(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _head(words, theme),
          Expanded(
            child: ColoredBox(
              color: consoleTheme(theme.brightness).background,
              child: _read == null
                  ? const SizedBox.expand()
                  : Padding(
                      padding: const EdgeInsets.all(_gap),
                      child: LayoutBuilder(
                        builder: (context, constraints) =>
                            _body(words, theme, constraints.biggest),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _head(AppLocalizations words, ThemeData theme) {
    final small = theme.textTheme.bodySmall;
    final quiet = quietIn(theme, small, null);
    return Container(
      height: 26,
      color: panelGround(theme.brightness),
      padding: const EdgeInsets.only(left: 8, right: 3),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(
              child: Text(
                _sizes(words),
                key: const ValueKey('changes-picture-sizes'),
                style: quiet,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_two != null)
              if (constraints.maxWidth >=
                  _leastSizes + _wordsWidth(words, small))
                for (final view in PictureView.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: _wordGap),
                    child: _word(words, theme, view),
                  )
              else
                MenuAnchor(
                  controller: _menu,
                  style: panelMenuStyle(theme),
                  menuChildren: WindowSized.all([
                    for (final view in PictureView.values)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: _word(words, theme, view),
                      ),
                  ]),
                  child: ChangesRow(
                    key: const ValueKey('changes-picture-views'),
                    act: widget.actOf(ActOf.menu),
                    onTap: () => _menu.isOpen ? _menu.close() : _menu.open(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          words.changesPictureView(widget.view.name),
                          style: small,
                        ),
                        Icon(Icons.expand_more, size: 14, color: quiet?.color),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _word(AppLocalizations words, ThemeData theme, PictureView view) {
    final small = theme.textTheme.bodySmall;
    final chosen = view == widget.view;
    return ChangesRow(
      key: ValueKey('changes-picture-view-${view.name}'),
      act: widget.actOf(ActOf.pictureView),
      chosen: chosen,
      onTap: () {
        _menu.close();
        widget.onView?.call(view);
        widget.onTouched();
      },
      child: Text(
        words.changesPictureView(view.name),
        style: chosen ? small : quietIn(theme, small, null),
      ),
    );
  }

  /// The size and the weight of both, what is alike said once.
  String _sizes(AppLocalizations words) {
    final read = _read;
    if (read == null) return '';
    String? size(_Side? side) => side?.image == null
        ? null
        : '${side!.image!.width} × ${side.image!.height}';
    final sizes = [?size(read.old), ?size(read.now)];
    final weights = [
      for (final side in [read.old, read.now].nonNulls)
        formatBytes(words, side.bytes.length),
    ];
    if (weights case [final was, final now] when was != now) {
      final cut = was.lastIndexOf(' ');
      if (now.endsWith(was.substring(cut))) weights[0] = was.substring(0, cut);
    }
    String both(List<String> of) => of.toSet().join(' → ');
    return [if (sizes.isNotEmpty) both(sizes), both(weights)].join(' · ');
  }

  Widget _body(AppLocalizations words, ThemeData theme, Size room) {
    final read = _read!;
    final two = _two;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    if (two == null || widget.view == PictureView.side) {
      return _beside(words, theme, room, ratio, [
        if (read.old case final old?)
          ('old', read.now == null ? null : words.changesPictureBefore, old),
        if (read.now case final now?)
          ('now', read.old == null ? null : words.changesPictureAfter, now),
      ]);
    }
    final (old, now) = two;
    _settle(PictureRoom(field: _fieldOf([old, now]), room: room, ratio: ratio));
    final view = widget.view, stand = widget.stand;
    final still = old.moves || now.moves ? words.changesPictureFrame : null;
    final viewer = ClipRect(
      child: CustomPaint(
        key: const ValueKey('changes-picture-shown'),
        painter: _PicturePainter(
          old: old,
          now: now,
          view: view,
          boxes: view == PictureView.diff ? _diff?.boxes ?? const [] : const [],
          stand: stand,
          room: _room!,
          zoom: _zoom,
          brightness: theme.brightness,
          accent: theme.colorScheme.primary,
        ),
        child: _viewer(room, const SizedBox.expand()),
      ),
    );
    return ListenableBuilder(
      listenable: stand,
      builder: (context, viewer) => Stack(
        fit: StackFit.expand,
        children: [
          if (view.turns)
            PlainPress(
              act: widget.actOf(ActOf.pictureSide),
              onPressed: stand.turn,
              child: viewer!,
            )
          else
            viewer!,
          if (view == PictureView.curtain)
            Positioned(
              key: const ValueKey('changes-picture-edge'),
              left: room.width * stand.edge - 10,
              width: 20,
              top: 0,
              bottom: 0,
              child: _Edge(
                stand: stand,
                width: room.width,
                onEnd: () =>
                    act(widget.actOf(ActOf.pictureView, by: ActBy.drag)),
              ),
            ),
          if (view.turns)
            _tag(theme, [
              if (stand.before)
                words.changesPictureBefore
              else
                words.changesPictureAfter,
              if (view == PictureView.diff) ?_found(words, old, now),
              ?still,
            ], key: 'said')
          else if (view == PictureView.curtain) ...[
            _tag(
              theme,
              [words.changesPictureBefore, ?still],
              key: 'before',
              most: room.width / 2 - _gap,
            ),
            _tag(
              theme,
              [words.changesPictureAfter],
              key: 'after',
              alignment: Alignment.topRight,
              most: room.width / 2 - _gap,
            ),
          ] else if (still != null)
            // The slider names the two.
            _tag(theme, [still], key: 'still'),
          if (view == PictureView.mix)
            Align(alignment: Alignment.bottomCenter, child: _slider(theme)),
        ],
      ),
      child: viewer,
    );
  }

  /// What was found of the two, in words; null while that is not long.
  String? _found(AppLocalizations words, _Side old, _Side now) {
    if (!_takes(old, now)) return words.changesPictureLarge;
    return switch (_diff) {
      null => _slow ? words.changesPictureLooking : null,
      PictureDiff(likeness: PictureLikeness.same) => words.changesPictureSame,
      PictureDiff(likeness: PictureLikeness.weak) => words.changesPictureWeak,
      PictureDiff(:final boxes) => words.changesPicturePlaces(boxes.length),
    };
  }

  static Size _fieldOf(Iterable<_Side> sides) => sides
      .where((side) => side.image != null)
      .map((side) => side.size)
      .fold(
        Size.zero,
        (most, size) => Size(
          math.max(most.width, size.width),
          math.max(most.height, size.height),
        ),
      );

  Widget _viewer(Size room, Widget child) => InteractiveViewer(
    transformationController: _zoom,
    minScale: _least,
    maxScale: _most,
    boundaryMargin: const EdgeInsets.all(double.infinity),
    child: SizedBox.fromSize(size: room, child: child),
  );

  /// [sides] apart, each with its name: one of them, or two beside each
  /// other, or one over the other in a narrow place.
  Widget _beside(
    AppLocalizations words,
    ThemeData theme,
    Size room,
    double ratio,
    List<(String, String?, _Side)> sides,
  ) {
    final two = sides.length > 1;
    final across = room.width >= _wideFrom;
    final pane = Size(
      two && across ? math.max(0, (room.width - _gap) / 2) : room.width,
      two && !across ? math.max(0, (room.height - _gap) / 2) : room.height,
    );
    _settle(
      PictureRoom(
        field: _fieldOf(sides.map((side) => side.$3)),
        room: pane,
        ratio: ratio,
      ),
    );
    final PictureRoom(:fitted, :fit) = _room!;
    Widget paned((String, String?, _Side) of) {
      final (key, called, side) = of;
      final image = side.image;
      return SizedBox.fromSize(
        key: ValueKey('changes-picture-$key'),
        size: pane,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image == null)
              Center(
                child: Text(
                  words.imageNotShown,
                  textAlign: TextAlign.center,
                  style: quietIn(theme, theme.textTheme.bodySmall, null),
                ),
              )
            else
              _viewer(
                pane,
                Stack(
                  children: [
                    Positioned(
                      left: fitted.left,
                      top: fitted.top,
                      width: image.width * fit,
                      height: image.height * fit,
                      child: CustomPaint(
                        painter: PictureCheckerboard(theme.brightness),
                        child: side.moves
                            ? Image.memory(
                                side.bytes,
                                fit: BoxFit.fill,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.medium,
                              )
                            : RawImage(
                                image: image,
                                fit: BoxFit.fill,
                                filterQuality: FilterQuality.medium,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            if (called != null) _tag(theme, [called], key: 'name-$key'),
          ],
        ),
      );
    }

    final panes = sides.map(paned).toList();
    if (!two) return panes.firstOrNull ?? const SizedBox.shrink();
    return Flex(
      direction: across ? Axis.horizontal : Axis.vertical,
      children: [
        panes.first,
        const SizedBox.square(dimension: _gap),
        panes.last,
      ],
    );
  }

  Widget _tag(
    ThemeData theme,
    List<String> said, {
    required String key,
    Alignment alignment = Alignment.topLeft,
    double most = double.infinity,
  }) => Align(
    alignment: alignment,
    child: IgnorePointer(
      child: Container(
        constraints: BoxConstraints(maxWidth: math.max(0, most)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: panelGround(theme.brightness).withValues(alpha: 0.92),
          border: Border.all(color: panelRule(theme)),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          said.join(' · '),
          key: ValueKey('changes-picture-$key'),
          style: theme.textTheme.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ),
  );

  Widget _slider(ThemeData theme) {
    final words = AppLocalizations.of(context)!;
    final small = theme.textTheme.bodySmall;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: panelGround(theme.brightness),
        border: Border.all(color: panelRule(theme)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(words.changesPictureBefore, style: small),
          Flexible(
            child: SizedBox(
              width: 200,
              height: 26,
              child: Slider(
                key: const ValueKey('changes-picture-mix'),
                value: widget.stand.mix,
                onChanged: (mix) => widget.stand.mix = mix,
                onChangeEnd: (_) =>
                    act(widget.actOf(ActOf.pictureView, by: ActBy.drag)),
              ),
            ),
          ),
          Text(words.changesPictureAfter, style: small),
        ],
      ),
    );
  }
}

/// The curtain's edge, wide enough to catch. It is of the view, not of the
/// picture: that zoomed or moved, the edge stays at hand.
class _Edge extends StatefulWidget {
  const _Edge({required this.stand, required this.width, required this.onEnd});

  final PictureStand stand;
  final double width;
  final VoidCallback onEnd;

  @override
  State<_Edge> createState() => _EdgeState();
}

class _EdgeState extends State<_Edge> {
  /// Where the pointer is, from the left of the view: past its end the edge
  /// waits for it there.
  double _at = 0;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeLeftRight,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (_) => _at = widget.stand.edge * widget.width,
      onHorizontalDragUpdate: (details) {
        _at += details.delta.dx;
        if (widget.width > 0) widget.stand.edge = _at / widget.width;
      },
      onHorizontalDragEnd: (_) => widget.onEnd(),
    ),
  );
}

/// Draws both versions as [view] says, in the points of the view, so that
/// the outlines are as thick whatever the zoom.
class _PicturePainter extends CustomPainter {
  _PicturePainter({
    required this.old,
    required this.now,
    required this.view,
    required this.boxes,
    required this.stand,
    required this.room,
    required this.zoom,
    required this.brightness,
    required this.accent,
  }) : super(repaint: Listenable.merge([stand, zoom]));

  final _Side old, now;
  final PictureView view;
  final List<PictureBox> boxes;
  final PictureStand stand;
  final PictureRoom room;
  final TransformationController zoom;
  final Brightness brightness;
  final Color accent;

  /// How far an outline stands off its place, and the least it is about.
  static const _off = 4.0, _least = 12.0;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size;
    final field = room.under(zoom.value);
    if (field.isEmpty || !field.isFinite) return;
    final scale = field.width / room.field.width;
    Rect of(_Side side) => field.topLeft & side.size * scale;
    canvas.save();
    canvas.clipRect(whole);
    switch (view) {
      case PictureView.curtain:
        final edge = size.width * stand.edge;
        for (final (side, part) in [
          (old, Rect.fromLTRB(0, 0, edge, size.height)),
          (now, Rect.fromLTRB(edge, 0, size.width, size.height)),
        ]) {
          if (part.isEmpty) continue;
          canvas.save();
          canvas.clipRect(part);
          _ground(canvas, of(side), part);
          _draw(canvas, side, of(side));
          canvas.restore();
        }
        final line = Paint()..color = accent;
        canvas.drawRect(Rect.fromLTWH(edge - 1, 0, 2, size.height), line);
        canvas.drawCircle(Offset(edge, size.height / 2), 9, line);
      case PictureView.mix:
        final mix = stand.mix;
        // The one fades as the other comes, their light added: what is clear
        // in both sums to the whole, and at an end only one is there.
        final shown = [if (mix < 1) (old, 1 - mix), if (mix > 0) (now, mix)];
        for (final (side, _) in shown) {
          _ground(canvas, of(side), whole);
        }
        canvas.saveLayer(whole, Paint());
        for (final (side, part) in shown) {
          _draw(canvas, side, of(side), part: part, blend: BlendMode.plus);
        }
        canvas.restore();
      case PictureView.diff || PictureView.swap || PictureView.side:
        final side = stand.before ? old : now;
        _ground(canvas, of(side), whole);
        _draw(canvas, side, of(side));
        _outline(canvas, whole, field.topLeft, scale);
    }
    canvas.restore();
  }

  void _draw(
    Canvas canvas,
    _Side side,
    Rect at, {
    double part = 1,
    BlendMode blend = BlendMode.srcOver,
  }) => canvas.drawImageRect(
    side.image!,
    Offset.zero & side.size,
    at,
    Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.from(alpha: part, red: 0, green: 0, blue: 0)
      ..blendMode = blend,
  );

  /// The squares under what is clear, as much of them as is seen.
  void _ground(Canvas canvas, Rect at, Rect seen) {
    final part = at.intersect(seen);
    if (part.isEmpty) return;
    // Two squares make the pattern again.
    const step = PictureCheckerboard.side * 2;
    final from = Offset(
      ((part.left - at.left) / step).floorToDouble() * step,
      ((part.top - at.top) / step).floorToDouble() * step,
    );
    canvas.save();
    canvas.clipRect(part);
    canvas.translate(at.left + from.dx, at.top + from.dy);
    PictureCheckerboard(brightness).paint(
      canvas,
      Size(part.right - at.left - from.dx, part.bottom - at.top - from.dy),
    );
    canvas.restore();
  }

  /// Quiets all but [boxes], and draws a line about each.
  void _outline(Canvas canvas, Rect whole, Offset origin, double scale) {
    if (boxes.isEmpty) return;
    final about = Path(), outside = Path();
    final clear = Paint()..blendMode = BlendMode.clear;
    canvas.saveLayer(whole, Paint());
    canvas.drawRect(
      whole,
      Paint()
        ..color = consoleTheme(brightness).background.withValues(alpha: 0.72),
    );
    for (final box in boxes) {
      final place = Rect.fromLTRB(
        origin.dx + box.left * scale,
        origin.dy + box.top * scale,
        origin.dx + box.right * scale,
        origin.dy + box.bottom * scale,
      );
      final at = Rect.fromCenter(
        center: place.center,
        width: math.max(place.width, _least),
        height: math.max(place.height, _least),
      ).inflate(_off);
      if (!at.overlaps(whole)) continue;
      canvas.drawRect(at, clear);
      about.addRect(at);
      outside.addRect(at.inflate(1.5));
    }
    canvas.restore();
    canvas
      ..drawPath(
        outside,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x8A000000),
      )
      ..drawPath(
        about,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = sectionHueColour(SectionHue.magenta, brightness),
      );
  }

  @override
  bool shouldRepaint(_PicturePainter before) =>
      before.old != old ||
      before.now != now ||
      before.view != view ||
      before.boxes != boxes ||
      before.stand != stand ||
      before.room != room ||
      before.zoom != zoom ||
      before.brightness != brightness ||
      before.accent != accent;
}
