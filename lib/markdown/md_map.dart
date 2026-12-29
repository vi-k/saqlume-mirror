import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'md_glyphs.dart';
import 'md_grid_view.dart';

/// A page as its map draws it: where the page and its part in sight stand,
/// and what draws the strokes under the window over that part.
typedef MdMapPage = ({
  MdMapFrame frame,
  void Function(Canvas canvas, Size size) strokes,
});

/// The map of a page of [MdGridView] on its right, as History's and
/// a file's changes': strokes where [page] draws them and a window over the
/// part in sight. A press takes the part in sight's middle there, a drag
/// takes the part in sight along, the wheel and the trackpad scroll the page
/// [pace] times as far; under the pointer, an outline of the window where
/// a press there takes the part in sight.
class MdPageMap extends StatefulWidget {
  const MdPageMap({
    super.key,
    required this.name,
    required this.grid,
    required this.width,
    required this.moved,
    required this.page,
  });

  /// The key of the map; of the line down its left, with `-rule` after it.
  final String name;
  final GlobalKey<MdGridViewState> grid;
  final double width;

  /// The line down the map's left, a line of its own out of [width].
  static const rule = 1.0;

  /// Told as the page scrolls or is laid out again.
  final Listenable moved;

  /// The page on a map of this height, a line of the page this high; null
  /// while there is no map to draw. Asked at each paint and press: the page
  /// is laid out by then.
  final MdMapPage? Function(double height, double line) page;

  /// How many times as far the page goes under the wheel or the trackpad
  /// over the map as over the page itself: «сделай скролл по карте
  /// быстрее, чем в истории» (the owner, 2026-11-26).
  static const pace = 4.0;

  @override
  State<MdPageMap> createState() => _MdPageMapState();
}

class _MdPageMapState extends State<MdPageMap> {
  /// Where the pointer is on the map, off it null: an outline of the window
  /// stands there as a press would take it, «на карте на указателе
  /// не выделяй строку истории, а показывай всё окно ... тултип убери» (the
  /// owner, 2026-11-26), where the stroke under it was lit and said its
  /// entry's words beside the map; its middle on the pointer wherever it
  /// is, «не выравнивай окно на карте» (2026-11-26), where on a stroke it
  /// took its entry to the top.
  final _aim = ValueNotifier<Offset?>(null);

  @override
  void dispose() {
    // The page the trackpad drags or holds from the map is let go once
    // the frame is over: a page gone with the map has let go of it itself
    // by then, and the end of the scroll is told up a tree that stays.
    if (_pad != null || _hold != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _padCancel());
    }
    _aim.dispose();
    super.dispose();
  }

  /// Where the pointer holds the window over the part in sight, from the
  /// window's top, while a drag takes it along: from where it was grabbed,
  /// as on the map of History 2, gone. A drag that took the part in sight's middle to
  /// the pointer at every move shook it, the map sliding under the pointer.
  double? _grab;

  /// The page held by two fingers down on the trackpad over the map, as
  /// over the page: its fling stops.
  ScrollHoldController? _hold;

  /// The page dragged by the trackpad over the map, [MdPageMap.pace]
  /// times as far, and flung on when the fingers leave it as over the page:
  /// «сейчас скролл на карте работает рывками, а в истории он плавный,
  /// не прерывается, когда я перестаю скроллить, а плавно доезжает» (the
  /// owner, 2026-11-27). Each move jumped the page until then, and it
  /// stopped dead when the fingers left.
  Drag? _pad;

  /// How high a line of the page is.
  var _line = 1.0;

  MdMapPage? _scaled(double height) => widget.page(height, _line);

  void _hover(Offset at) => _aim.value = at;

  /// Where down the page a press at [y] on the map takes the part in sight
  /// to start: the place pressed to its middle, «при нажатии на minimap
  /// точка пусть становится центром окна, а не верхом» (the owner,
  /// 2026-11-15), wherever it is: «не выравнивай окно на карте» (the
  /// owner, 2026-11-26), where a press on a stroke took its entry to the
  /// top. The part in sight not past the page's last line on the bottom,
  /// as the window on the map goes.
  ///
  /// Its top on a line's: «выравнивай окно так, чтобы при открытии не было
  /// половинок строк, чтобы все строки помещались целиком» (the owner,
  /// 2026-11-26). At the page's end it rests as the page does, its last
  /// line on the bottom.
  double _goal(double y, MdMapPage scaled) {
    final frame = scaled.frame;
    final middle = frame.inPage(y) - frame.view / 2;
    return math.min(
      math.max(0.0, (middle / _line).round() * _line),
      math.max(0.0, frame.whole - frame.view),
    );
  }

  /// Where on the map the window stands as a press at the pointer would
  /// take it, while the pointer is on the map and drags nothing.
  double? _aimed(MdMapPage scaled) {
    final at = _aim.value;
    return at == null ? null : scaled.frame.mapY(_goal(at.dy, scaled));
  }

  /// The place pressed to the part in sight's middle; nothing lit on the
  /// page: «при нажатии ничего не подчеркивай цветом в истории» (the
  /// owner, 2026-11-26), where the entry of a stroke pressed lit and faded.
  void _press(Offset at, double height) {
    final scaled = _scaled(height);
    if (scaled == null) return;
    widget.grid.currentState?.scrollTo(_goal(at.dy, scaled));
  }

  /// The window over the part in sight grabbed at [y]: where the pointer
  /// is on it, or, off it, brought under the pointer first.
  void _take(double y, MdMapPage scaled) {
    final frame = scaled.frame;
    final from = frame.windowTop;
    if (y >= from && y <= from + frame.windowHeight) {
      _grab = y - from;
      return;
    }
    final grab = _grab = frame.windowHeight / 2;
    widget.grid.currentState?.scrollTo(frame.topFor(y - grab));
  }

  void _dragStart(DragStartDetails details, double height) {
    // The window goes with the drag: the one a press would take is put
    // away till the pointer moves again.
    _aim.value = null;
    _grab = null;
    final scaled = _scaled(height);
    if (scaled == null) return;
    _take(details.localPosition.dy, scaled);
  }

  void _dragUpdate(DragUpdateDetails details, double height) {
    final grid = widget.grid.currentState;
    final scaled = _scaled(height);
    if (grid == null || scaled == null) return;
    final y = details.localPosition.dy;
    final grab = _grab;
    if (grab == null) return;
    grid.scrollTo(scaled.frame.topFor(y - grab));
  }

  void _padDown(DragDownDetails _) {
    _hold = widget.grid.currentState?.hold(() => _hold = null);
  }

  void _padStart(DragStartDetails details) {
    _aim.value = null;
    _pad = widget.grid.currentState?.drag(details, () => _pad = null);
    _hold = null;
  }

  void _padUpdate(DragUpdateDetails details) => _pad?.update(
    DragUpdateDetails(
      sourceTimeStamp: details.sourceTimeStamp,
      delta: details.delta * MdPageMap.pace,
      primaryDelta: details.primaryDelta == null
          ? null
          : details.primaryDelta! * MdPageMap.pace,
      globalPosition: details.globalPosition,
      localPosition: details.localPosition,
    ),
  );

  void _padEnd(DragEndDetails details) => _pad?.end(
    DragEndDetails(
      velocity: Velocity(
        pixelsPerSecond: details.velocity.pixelsPerSecond * MdPageMap.pace,
      ),
      primaryVelocity: details.primaryVelocity == null
          ? null
          : details.primaryVelocity! * MdPageMap.pace,
      globalPosition: details.globalPosition,
      localPosition: details.localPosition,
    ),
  );

  void _padCancel() {
    _hold?.cancel();
    _pad?.cancel();
  }

  /// The gestures over the map: a press, a drag of the window by the
  /// mouse from where it went down, and the trackpad's, set as the page's
  /// own [Scrollable] sets its drag, so that it flings the same.
  Map<Type, GestureRecognizerFactory> _gestures(
    BuildContext context,
    double height,
  ) {
    final scrolling = ScrollConfiguration.of(context);
    final physics = scrolling.getScrollPhysics(context);
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    return {
      TapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            TapGestureRecognizer.new,
            (tap) => tap.onTapUp = (details) {
              _press(details.localPosition, height);
            },
          ),
      VerticalDragGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
            () => VerticalDragGestureRecognizer(supportedDevices: _grabbing),
            (drag) => drag
              // Where the drag went down, to take the window there.
              ..dragStartBehavior = DragStartBehavior.down
              ..onStart = (details) {
                _dragStart(details, height);
              }
              ..onUpdate = (details) {
                _dragUpdate(details, height);
              }
              ..onEnd = (_) {
                _grab = null;
              }
              ..onCancel = () => _grab = null,
          ),
      _PadDrag: GestureRecognizerFactoryWithHandlers<_PadDrag>(
        _PadDrag.new,
        (drag) => drag
          ..onDown = _padDown
          ..onStart = _padStart
          ..onUpdate = _padUpdate
          ..onEnd = _padEnd
          ..onCancel = _padCancel
          ..minFlingDistance = physics.minFlingDistance
          ..minFlingVelocity = physics.minFlingVelocity
          ..maxFlingVelocity = physics.maxFlingVelocity
          ..velocityTrackerBuilder = scrolling.velocityTrackerBuilder(context)
          ..gestureSettings = settings,
      ),
    };
  }

  /// What drags the window over the map: every pointer but the trackpad,
  /// whose drag scrolls the page.
  static const _grabbing = {
    PointerDeviceKind.mouse,
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.unknown,
  };

  /// The wheel over the map: the page goes as under it over the page,
  /// [MdPageMap.pace] times as far.
  void _wheel(PointerSignalEvent event, double height) {
    if (event is! PointerScrollEvent) return;
    final by = event.scrollDelta.dy;
    if (by == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final scaled = _scaled(height);
      if (scaled == null) return;
      widget.grid.currentState?.scrollTo(
        scaled.frame.top + by * MdPageMap.pace,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final paint = MdPaint.of(context, claudeLinks: true);
    final glyph = MdGlyphs.cellFor(paint, MediaQuery.textScalerOf(context));
    _line = glyph.height;
    final width = widget.width;
    // The line down the map's left, a line of its own beside the map, not
    // over it: «левая сторона окна в minimap перекрашивается серой
    // границей. и линии "Сейчас", кажется, смещены влево. ... сделай её
    // самостоятельной, вне поля minimap» (the owner's TODO.md,
    // 2026-11-16).
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) => CustomPaint(
            key: ValueKey('${widget.name}-rule'),
            size: const Size(MdPageMap.rule, double.infinity),
            painter: _RulePainter(
              shown: () => _scaled(box.maxHeight) != null,
              // The panels' dividers' own, as a [VerticalDivider] draws it
              // in the window's theme.
              colour:
                  DividerTheme.of(context).color ??
                  Theme.of(context).colorScheme.outlineVariant,
              repaint: widget.moved,
            ),
          ),
        ),
        SizedBox(
          key: ValueKey(widget.name),
          width: width,
          child: LayoutBuilder(
            builder: (context, box) {
              final height = box.maxHeight;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: MouseRegion(
                      onHover: (event) => _hover(event.localPosition),
                      onExit: (_) => _aim.value = null,
                      child: Listener(
                        onPointerSignal: (event) => _wheel(event, height),
                        child: RawGestureDetector(
                          behavior: HitTestBehavior.opaque,
                          gestures: _gestures(context, height),
                          child: CustomPaint(
                            painter: _MapPainter(
                              scaled: () => _scaled(height),
                              aimed: _aimed,
                              ground: Theme.of(context).colorScheme.surfaceDim,
                              repaint: Listenable.merge([widget.moved, _aim]),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The trackpad's drag over History's map, apart from the mouse's: it
/// starts where the slop is passed, as the page's own drag does, not where
/// the fingers went down.
final class _PadDrag extends VerticalDragGestureRecognizer {
  _PadDrag() : super(supportedDevices: const {PointerDeviceKind.trackpad});
}

/// The line down the map's left, while the map draws.
class _RulePainter extends CustomPainter {
  _RulePainter({required this.shown, required this.colour, super.repaint});

  final bool Function() shown;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    if (shown()) canvas.drawRect(Offset.zero & size, Paint()..color = colour);
  }

  @override
  bool shouldRepaint(_RulePainter old) => true;
}

/// The map's strokes and the window over the part in sight, read when it
/// paints: the page is laid out by then.
class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.scaled,
    required this.aimed,
    required this.ground,
    super.repaint,
  });

  final MdMapPage? Function() scaled;

  /// Where on the map the window stands under the pointer, as a press there
  /// would take it ([_MdPageMapState._aim]); null off the map.
  final double? Function(MdMapPage map) aimed;

  /// The window status bar's ground (`colorScheme.surfaceDim`): «сделай фон
  /// minimap таким же как фон статус бара» (the owner, 2026-11-15).
  final Color ground;

  /// The least the window is drawn high: a long file's changes stand on the
  /// map whole, and the part in sight of one of ten thousand lines came to
  /// a point or two.
  static const _least = 6.0;

  @override
  void paint(Canvas canvas, Size size) {
    final map = scaled();
    if (map == null) return;
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = ground);
    map.strokes(canvas, size);
    // All of the page in sight: nowhere to go.
    if (map.frame.whole <= map.frame.view + 1) return;
    final high = math.max(map.frame.windowHeight, _least);
    Rect windowAt(double top) => Rect.fromLTWH(
      0,
      (top - (high - map.frame.windowHeight) / 2).clamp(
        math.min(0.0, top),
        math.max(top, size.height - high),
      ),
      size.width,
      high,
    );
    // The window over the part in sight, History 2's: a light grey on
    // a ground it lets through, over the strokes: «окно в карте сделай как
    // в истории 2» (the owner, 2026-11-26), where it was a frame of
    // History's colour.
    // Its ground alone, the map's width: «убери рамку окна, оставь только
    // фон» (the owner, 2026-11-26).
    final window = mdMapWindow.withValues(alpha: 0.3);
    canvas.drawRect(windowAt(map.frame.windowTop), Paint()..color = window);
    // Under the pointer, where a press there takes the part in sight
    // ([aimed]): an outline of the window's ground, the window kept:
    // «текущее окно с карты не убирай. окно под указателем показывай
    // в виде контура без фона. цвета контура - как цвет фона текущего
    // окна» (the owner, 2026-11-26).
    final aim = aimed(map);
    if (aim != null) {
      canvas.drawRect(
        windowAt(aim).deflate(0.5),
        Paint()
          ..color = window
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => true;
}

/// The window over the part in sight on a page's map, History's, as
/// History 2's was: «сделай окно светло серым с полупрозрачным фоном» (the owner,
/// 2026-11-20), «окно в карте сделай как в истории 2» (2026-11-26).
const mdMapWindow = Color(0xFFC8C8C8);

/// Where a page and its part in sight stand on a map, which draws the page
/// at [scale]; History's, at one scale whatever the page's length: «mini map
/// не растягивай на всю область - пусть он будет всегда в одном масштабе.
/// когда маленький - прижат к низу. а при превышении - показывать только
/// часть. показывать так, чтобы при скролле чата окно в minimap плавно
/// поднималось снизу вверх» (the owner, 2026-11-20). A page drawn shorter
/// than the map stands at its bottom. A longer one slides under it: its end
/// at the map's bottom while the page shows its end, its start at the map's
/// top while the page shows its start, so that the window over the part in
/// sight goes up the map at an even pace as the page scrolls up.
@immutable
final class MdMapFrame {
  const MdMapFrame({
    required this.whole,
    required this.view,
    required this.top,
    required this.height,
    required this.scale,
  });

  /// How long the page is, how much of it is in sight, and how far down it
  /// the part in sight starts.
  final double whole;
  final double view;
  final double top;

  /// How high the map is.
  final double height;
  final double scale;

  double get _run => math.max(0.0, whole - view);

  /// How far the page's drawing runs past the map; none while it fits.
  double get _over => math.max(0.0, whole * scale - height);

  /// How far below the map's top the drawing starts: a short page stands at
  /// the bottom.
  double get _base => math.max(0.0, height - whole * scale);

  /// How far the drawing is slid up: none at the page's start, all of what
  /// runs past the map at its end.
  double get _slid => _run <= 0 ? 0 : _over * (top.clamp(0.0, _run) / _run);

  /// Where on the map a place [inPage] points down the page stands.
  double mapY(double inPage) => _base + inPage * scale - _slid;

  /// Where on the map the window over the part in sight starts.
  double get windowTop => mapY(top.clamp(0.0, _run));

  /// How high the window is.
  double get windowHeight => view * scale;

  /// How far the window goes on the map for a point the page scrolls.
  double get pace => _over <= 0 || _run <= 0
      ? scale
      : math.max((height - view * scale) / _run, 1e-6);

  /// How far down the page the part in sight starts with the window's top
  /// at [y] on the map.
  double topFor(double y) => ((y - _base) / pace).clamp(0.0, _run);

  /// The place down the page that stands at [y] on the map.
  double inPage(double y) => (y - _base + _slid) / scale;
}
