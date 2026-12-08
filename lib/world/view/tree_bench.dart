import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../sim/preset.dart';
import 'tree_signs.dart';

/// A static, debug-only catalogue drawn at the World's scale.
class TreeBench extends StatefulWidget {
  const TreeBench({super.key, required this.mapScale, required this.onClose});

  /// Pixels per map unit when the World page opened this bench.
  final double mapScale;
  final VoidCallback onClose;

  @override
  State<TreeBench> createState() => _TreeBenchState();
}

class _TreeBenchState extends State<TreeBench> {
  final _transform = TransformationController();
  Size _viewport = Size.zero;
  Size _board = Size.zero;
  bool _clampScheduled = false;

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
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final names = [for (final tree in Tree.values) words.worldTree(tree.name)];
    return Material(
      key: const Key('tree-bench'),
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
                  key: const Key('tree-bench-close'),
                  onPressed: widget.onClose,
                  child: const Text('Назад в Мир'),
                ),
                Text(
                  'Все деревья · ${Tree.values.length}',
                  style: theme.textTheme.titleSmall,
                ),
                for (final zoom in [1, 2, 4])
                  TextButton(
                    key: Key('tree-bench-zoom-$zoom'),
                    onPressed: () => _zoom(zoom.toDouble()),
                    child: Text('×$zoom'),
                  ),
                ValueListenableBuilder(
                  valueListenable: _transform,
                  builder: (context, matrix, _) => Text(
                    '×${matrix.getMaxScaleOnAxis().toStringAsFixed(1)}',
                    key: const Key('tree-bench-zoom-value'),
                  ),
                ),
                TextButton(
                  key: const Key('tree-bench-reset'),
                  onPressed: () => _transform.value = Matrix4.identity(),
                  child: const Text('К началу'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(
              '×1 — масштаб Мира · карту можно перетаскивать',
              style: theme.textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewport = constraints.biggest;
                final layout = TreeBenchLayout(viewport, widget.mapScale);
                _layoutChanged(viewport, layout.size);
                return ClipRect(
                  child: InteractiveViewer(
                    key: const Key('tree-bench-viewer'),
                    transformationController: _transform,
                    constrained: false,
                    alignment: Alignment.topLeft,
                    minScale: 1,
                    maxScale: 4,
                    boundaryMargin: const EdgeInsets.all(24),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: layout.size,
                        painter: TreeBenchPainter(
                          layout: layout,
                          names: names,
                          brightness: Brightness.light,
                          fontFamily: theme.textTheme.labelMedium?.fontFamily,
                        ),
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

/// Tiles leave enough space for each adult tree without fitting its drawing.
final class TreeBenchLayout {
  TreeBenchLayout(Size viewport, this.mapScale) {
    cell = Size(
      math.max(136, 20 * mapScale + 24),
      math.max(104, 20 * mapScale + 72),
    );
    columns = ((viewport.width - 32) / cell.width).floor().clamp(1, 10);
    final rows = (Tree.values.length / columns).ceil();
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

  Offset foot(int index) =>
      origin(index) + Offset(cell.width / 2, 42 + 15 * mapScale);
}

/// All species use exactly the same models and growth as adult map trees.
class TreeBenchPainter extends CustomPainter {
  TreeBenchPainter({
    required this.layout,
    required this.names,
    required this.brightness,
    this.fontFamily,
  });
  final TreeBenchLayout layout;
  final List<String> names;
  final Brightness brightness;
  final String? fontFamily;

  void _label(Canvas canvas, String text, Offset at, Color color, double size) {
    final label = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: size, fontFamily: fontFamily, color: color),
      ),
      maxLines: 2,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: layout.cell.width - 22);
    label.paint(canvas, at);
    label.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dark = brightness == Brightness.dark;
    canvas.drawColor(Color(dark ? 0xff415335 : 0xffbcca9e), BlendMode.src);
    final tile = Paint()..color = Color(dark ? 0xff536641 : 0xffcdd9b0);
    final ink = Color(dark ? 0xfff1f0dc : 0xff35452d);
    for (var i = 0; i < Tree.values.length; i++) {
      final origin = layout.origin(i);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          origin & Size(layout.cell.width - 6, layout.cell.height - 6),
          const Radius.circular(8),
        ),
        tile,
      );
      _label(canvas, names[i], origin + const Offset(8, 8), ink, 12);
      final foot = layout.foot(i);
      TreeSigns.of(brightness)
          .paint(canvas, Tree.values[i], foot.dx, foot.dy, layout.mapScale);
      if (TreeSigns.redesigned.contains(Tree.values[i])) {
        _label(
          canvas,
          'новая модель',
          origin + Offset(8, layout.cell.height - 22),
          Color(dark ? 0xffd6efaa : 0xff365a20),
          10,
        );
      }
    }
  }

  @override
  bool shouldRepaint(TreeBenchPainter old) =>
      old.layout.mapScale != layout.mapScale ||
      old.layout.size != layout.size ||
      old.layout.columns != layout.columns ||
      old.brightness != brightness ||
      !listEquals(old.names, names) ||
      old.fontFamily != fontFamily;
}
