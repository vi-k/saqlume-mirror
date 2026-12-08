import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../sim/nature/species.dart';
import 'animal_bench_frame.dart';
import 'animal_gaits.dart';
import 'animal_models.dart';
import 'animal_signs.dart';

/// A debug-only, isolated catalogue of the map's animal drawings.
class AnimalBench extends StatefulWidget {
  const AnimalBench({
    super.key,
    required this.mapScale,
    required this.onClose,
    this.windowInSight,
  });

  /// Pixels per map unit on the World page before the bench was opened.
  final double mapScale;
  final VoidCallback onClose;
  final ValueListenable<bool>? windowInSight;

  @override
  State<AnimalBench> createState() => _AnimalBenchState();
}

class _AnimalBenchState extends State<AnimalBench>
    with SingleTickerProviderStateMixin {
  final _time = ValueNotifier<double>(0);
  final _phase = ValueNotifier(AnimalBenchPhase.walking);
  final _transform = TransformationController();
  late final Ticker _ticker;
  late final AppLifecycleListener _lifecycle;
  bool _paused = false;
  double _pace = 1;
  final _gaits = <Species, AnimalGait>{};
  bool _appShown = true;
  bool _tickerMode = true;
  double _startedAt = 0;
  Duration _lastDraw = Duration.zero;
  Size _viewport = Size.zero;
  Size _board = Size.zero;
  bool _clampScheduled = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _appShown = _shown(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _appShown = _shown(state);
        _syncTicker();
      },
    );
    widget.windowInSight?.addListener(_syncTicker);
  }

  static bool _shown(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
    _ => true,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerMode = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(AnimalBench oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windowInSight != widget.windowInSight) {
      oldWidget.windowInSight?.removeListener(_syncTicker);
      widget.windowInSight?.addListener(_syncTicker);
    }
    _syncTicker();
  }

  void _syncTicker() {
    final run =
        !_paused &&
        _appShown &&
        _tickerMode &&
        (widget.windowInSight?.value ?? true);
    if (run && !_ticker.isActive) {
      _startedAt = _time.value;
      _lastDraw = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    if (elapsed - _lastDraw < const Duration(milliseconds: 33)) return;
    _lastDraw = elapsed;
    _time.value = _startedAt + elapsed.inMicroseconds / 1000000;
    _phase.value = AnimalBenchFrame.at(_time.value).phase;
  }

  void _zoom(double value) {
    if (_viewport.isEmpty) return;
    final zoom = value.clamp(1.0, 4.0);
    final center = _viewport.center(Offset.zero);
    final scene = _transform.toScene(center);
    final x = (center.dx - scene.dx * zoom).clamp(
      math.min(0.0, _viewport.width - _board.width * zoom) - 24,
      24.0,
    );
    final y = (center.dy - scene.dy * zoom).clamp(
      math.min(0.0, _viewport.height - _board.height * zoom) - 24,
      24.0,
    );
    _transform.value = Matrix4.diagonal3Values(zoom, zoom, 1)
      ..setTranslationRaw(x, y, 0);
  }

  void _layoutChanged(Size viewport, Size board) {
    if (_viewport == viewport && _board == board) return;
    _viewport = viewport;
    _board = board;
    if (_clampScheduled) return;
    _clampScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clampScheduled = false;
      if (!mounted) return;
      final matrix = _transform.value;
      final zoom = matrix.getMaxScaleOnAxis();
      final x = matrix.storage[12].clamp(
        math.min(0.0, _viewport.width - _board.width * zoom) - 24,
        24.0,
      );
      final y = matrix.storage[13].clamp(
        math.min(0.0, _viewport.height - _board.height * zoom) - 24,
        24.0,
      );
      if (x != matrix.storage[12] || y != matrix.storage[13]) {
        _transform.value = matrix.clone()..setTranslationRaw(x, y, 0);
      }
    });
  }

  @override
  void dispose() {
    widget.windowInSight?.removeListener(_syncTicker);
    _lifecycle.dispose();
    _ticker.dispose();
    _time.dispose();
    _phase.dispose();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final names = [
      for (final s in Species.values) words.worldSpeciesOne(s.name),
    ];
    return Material(
      key: const Key('animal-bench'),
      color: theme.colorScheme.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  key: const Key('animal-bench-close'),
                  onPressed: widget.onClose,
                  child: const Text('Назад в Мир'),
                ),
                Text(
                  'Все животные · ${Species.values.length}',
                  style: theme.textTheme.titleSmall,
                ),
                TextButton(
                  key: const Key('animal-bench-pause'),
                  onPressed: () {
                    setState(() => _paused = !_paused);
                    _syncTicker();
                  },
                  child: Text(_paused ? 'Продолжить' : 'Пауза'),
                ),
                for (final (key, label, pace) in [
                  ('walk', 'Шаг', 1.0),
                  ('trot', 'Рысь', 1.5),
                  ('gallop', 'Галоп', 2.2),
                ])
                  ChoiceChip(
                    key: Key('animal-bench-$key'),
                    label: Text(label),
                    selected: _pace == pace,
                    onSelected: (_) => setState(() {
                      _pace = pace;
                      _gaits.clear();
                    }),
                  ),
                for (final zoom in [1, 2, 4])
                  TextButton(
                    key: Key('animal-bench-zoom-$zoom'),
                    onPressed: () => _zoom(zoom.toDouble()),
                    child: Text('×$zoom'),
                  ),
                ValueListenableBuilder(
                  valueListenable: _transform,
                  builder: (context, matrix, _) => Text(
                    '×${matrix.getMaxScaleOnAxis().toStringAsFixed(1)}',
                    key: const Key('animal-bench-zoom-value'),
                  ),
                ),
                TextButton(
                  key: const Key('animal-bench-reset'),
                  onPressed: () => _transform.value = Matrix4.identity(),
                  child: const Text('К началу'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: ValueListenableBuilder(
              valueListenable: _phase,
              builder: (context, phase, _) => Text(
                '${phase.label} · ×1 — масштаб Мира · карту можно перетаскивать',
                key: const Key('animal-bench-current-phase'),
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewport = constraints.biggest;
                final layout = AnimalBenchLayout(viewport, widget.mapScale);
                _layoutChanged(viewport, layout.size);
                return ClipRect(
                  child: InteractiveViewer(
                    key: const Key('animal-bench-viewer'),
                    transformationController: _transform,
                    constrained: false,
                    alignment: Alignment.topLeft,
                    minScale: 1,
                    maxScale: 4,
                    boundaryMargin: const EdgeInsets.all(24),
                    child: SizedBox.fromSize(
                      size: layout.size,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: _BenchGround(
                                  layout,
                                  names,
                                  Brightness.light,
                                  theme.textTheme.labelMedium?.fontFamily,
                                ),
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: AnimalBenchPainter(
                                  layout: layout,
                                  time: _time,
                                  pace: _pace,
                                  gaits: _gaits,
                                  brightness: Brightness.light,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Pixel positions of separate tracks; animal sizes never fit to their tiles.
final class AnimalBenchLayout {
  AnimalBenchLayout(Size viewport, this.mapScale) {
    cell = Size(
      math.max(112, 76 * mapScale + 16),
      math.max(104, 56 * mapScale + 44),
    );
    columns = ((viewport.width - 32) / cell.width).floor().clamp(1, 10);
    final rows = (Species.values.length / columns).ceil();
    size = Size(
      math.max(viewport.width, columns * cell.width + 32),
      math.max(viewport.height, rows * cell.height + 32),
    );
  }
  final double mapScale;
  late final Size cell;
  late final int columns;
  late final Size size;

  Offset origin(int index) => Offset(
    16 + (index % columns) * cell.width,
    16 + (index ~/ columns) * cell.height,
  );
  Offset center(int index) =>
      origin(index) + Offset(cell.width / 2, 32 + 35 * mapScale);
}

class _BenchGround extends CustomPainter {
  _BenchGround(this.layout, this.names, this.brightness, this.fontFamily);
  final AnimalBenchLayout layout;
  final List<String> names;
  final String? fontFamily;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = brightness == Brightness.dark;
    canvas.drawColor(Color(dark ? 0xff415335 : 0xffbcca9e), BlendMode.src);
    final tile = Paint()..color = Color(dark ? 0xff536641 : 0xffcdd9b0);
    final track = Paint()
      ..color = Color(dark ? 0xff71835d : 0xffa5b38a)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var i = 0; i < Species.values.length; i++) {
      final origin = layout.origin(i);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          origin & Size(layout.cell.width - 6, layout.cell.height - 6),
          const Radius.circular(8),
        ),
        tile,
      );
      final label = TextPainter(
        text: TextSpan(
          text: names[i],
          style: TextStyle(
            fontSize: 12,
            fontFamily: fontFamily,
            color: Color(dark ? 0xfff1f0dc : 0xff35452d),
          ),
        ),
        maxLines: 2,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: layout.cell.width - 22);
      label.paint(canvas, origin + const Offset(8, 8));
      label.dispose();
      if (AnimalModels.supports(Species.values[i])) {
        final badge = TextPainter(
          text: TextSpan(
            text: 'новая модель',
            style: TextStyle(
              fontSize: 10,
              fontFamily: fontFamily,
              fontWeight: FontWeight.w600,
              color: Color(dark ? 0xffd6efaa : 0xff365a20),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: layout.cell.width - 22);
        badge.paint(canvas, origin + Offset(8, layout.cell.height - 22));
        badge.dispose();
      }
      final center = layout.center(i);
      for (var k = -2; k <= 2; k++) {
        final point = center + Offset(k * 10.0, k * 5.0) * layout.mapScale;
        canvas.drawLine(
          point + Offset(0, -2 * layout.mapScale),
          point + Offset(0, 2 * layout.mapScale),
          track,
        );
      }
      canvas.drawLine(
        center - Offset(22, 11) * layout.mapScale,
        center + Offset(22, 11) * layout.mapScale,
        track,
      );
    }
  }

  @override
  bool shouldRepaint(_BenchGround old) =>
      old.layout.mapScale != layout.mapScale ||
      old.layout.size != layout.size ||
      old.layout.columns != layout.columns ||
      old.brightness != brightness ||
      !listEquals(old.names, names) ||
      old.fontFamily != fontFamily;
}

/// The same grounded movement used by the World, along marked straight lanes.
class AnimalBenchPainter extends CustomPainter {
  AnimalBenchPainter({
    required this.layout,
    required this.time,
    required this.brightness,
    this.pace = 1,
    Map<Species, AnimalGait>? gaits,
  }) : _gaits = gaits ?? {},
       super(repaint: time);
  final AnimalBenchLayout layout;
  final ValueListenable<double> time;
  final Brightness brightness;
  final double pace;
  final Map<Species, AnimalGait> _gaits;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = AnimalBenchFrame.at(time.value);
    for (var i = 0; i < Species.values.length; i++) {
      final species = Species.values[i];
      final walking = frame.phase == AnimalBenchPhase.walking;
      final distance = species.speed * pace * math.min(time.value % 14, 8);
      const length = 44 / 12;
      final along = distance % (2 * length);
      final returning = along >= length;
      final x = returning ? 2 * length - along : along;
      final position = Offset(x * 12 - 22, x * 6 - 11);
      final dir = returning ? 2 : 0;
      final gait = walking
          ? _gaits
                .putIfAbsent(species, () => AnimalGait(species))
                .at(
                  map: Offset(x, 0),
                  ground: position,
                  seconds: time.value,
                  dir: dir,
                  age: 3,
                )
          : null;
      if (!walking) _gaits.remove(species);
      final center = layout.center(i);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(layout.mapScale);
      AnimalSigns.paint(
        canvas,
        Species.values[i],
        position.dx,
        position.dy,
        dir,
        brightness,
        age: 3,
        stride: gait == null ? 0 : math.sin(gait.phase * 2 * math.pi),
        hopPhase: gait == null ? null : gait.phase % 1,
        gaitPhase: gait == null ? null : gait.phase % 1,
        gait: gait,
        grazing: frame.grazing,
        mousing: species == Species.fox ? frame.mousing : null,
      );
      if (gait != null) {
        final contactPaint = Paint()..color = const Color(0xff28622c);
        for (final foot in gait.contacts) {
          if (foot.planted) canvas.drawCircle(foot.point, .22, contactPaint);
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(AnimalBenchPainter old) =>
      old.layout.mapScale != layout.mapScale ||
      old.layout.size != layout.size ||
      old.layout.columns != layout.columns ||
      old.time != time ||
      old.pace != pace ||
      old.brightness != brightness;
}
