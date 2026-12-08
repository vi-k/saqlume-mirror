import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/formatting.dart';
import '../../l10n/app_localizations.dart';

/// Shares a hovered time between the charts in one window.
class ChartCursorScope extends StatefulWidget {
  const ChartCursorScope({super.key, required this.child});
  final Widget child;

  @override
  State<ChartCursorScope> createState() => _ChartCursorScopeState();
}

class _ChartCursorScopeState extends State<ChartCursorScope> {
  final _cursor = _Cursor();

  @override
  void dispose() {
    _cursor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _CursorProvider(cursor: _cursor, child: widget.child);
}

class _CursorProvider extends InheritedWidget {
  const _CursorProvider({required this.cursor, required super.child});
  final _Cursor cursor;

  @override
  bool updateShouldNotify(_CursorProvider oldWidget) =>
      cursor != oldWidget.cursor;
}

typedef _Selection = ({Object owner, DateTime at, Offset position});

class _Cursor extends ValueNotifier<_Selection?> {
  _Cursor() : super(null);
  bool _closed = false;

  void clear(Object owner) {
    if (!_closed && identical(value?.owner, owner)) value = null;
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

/// Pointer handling, synchronized vertical lines and an unclipped value tooltip.
/// The expensive chart remains a separate repaint boundary while the pointer moves.
class ChartCursor extends StatefulWidget {
  const ChartCursor({
    super.key,
    required this.start,
    required this.end,
    required this.insets,
    required this.valuesAt,
    required this.child,
  });

  final DateTime start;
  final DateTime end;
  final EdgeInsets insets;
  final List<String> Function(DateTime at) valuesAt;
  final Widget child;

  @override
  State<ChartCursor> createState() => _ChartCursorState();
}

class _ChartCursorState extends State<ChartCursor> {
  final _local = _Cursor();
  final _owner = Object();
  final _overlay = OverlayPortalController();
  late _Cursor _cursor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cursor =
        context.dependOnInheritedWidgetOfExactType<_CursorProvider>()?.cursor ??
        _local;
  }

  @override
  void dispose() {
    final cursor = _cursor;
    // A removed chart gets no mouse-exit event. Notify remaining siblings after
    // their current build, and leave a newly hovered owner alone.
    WidgetsBinding.instance.addPostFrameCallback((_) => cursor.clear(_owner));
    _local.dispose();
    super.dispose();
  }

  void _move(PointerEvent event, double width) {
    if (width <= 0 || !widget.end.isAfter(widget.start)) return;
    final fraction = (event.localPosition.dx / width).clamp(0.0, 1.0);
    _cursor.value = (
      owner: _owner,
      at: widget.start.add(
        Duration(
          microseconds:
              (widget.end.difference(widget.start).inMicroseconds * fraction)
                  .round(),
        ),
      ),
      position: event.position,
    );
    _overlay.show();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_Selection?>(
    valueListenable: _cursor,
    child: RepaintBoundary(child: widget.child),
    builder: (context, selection, child) {
      final visible =
          selection != null &&
          !selection.at.isBefore(widget.start) &&
          !selection.at.isAfter(widget.end) &&
          widget.end.isAfter(widget.start);
      return OverlayPortal(
        controller: _overlay,
        overlayChildBuilder: (context) {
          if (!visible || !identical(selection.owner, _owner)) {
            return const SizedBox.shrink();
          }
          final words = AppLocalizations.of(context)!;
          final values = widget.valuesAt(selection.at);
          return IgnorePointer(
            child: CustomSingleChildLayout(
              delegate: _TooltipPosition(selection.position),
              child: Material(
                key: const Key('chart-value-tooltip'),
                elevation: 4,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: DefaultTextStyle(
                    style: Theme.of(context).textTheme.bodySmall!,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formatDayAndTime(words, selection.at),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        for (final value
                            in values.isEmpty
                                ? [words.chartHoverNoData]
                                : values)
                          Text(value),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth - widget.insets.horizontal;
            final height = constraints.maxHeight - widget.insets.vertical;
            return Stack(
              children: [
                Positioned.fill(child: child!),
                if (width > 0 && height > 0) ...[
                  Positioned(
                    left: widget.insets.left,
                    right: widget.insets.right,
                    top: widget.insets.top,
                    bottom: widget.insets.bottom,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.precise,
                      opaque: false,
                      onEnter: (event) => _move(event, width),
                      onHover: (event) => _move(event, width),
                      onExit: (_) {
                        _cursor.clear(_owner);
                        _overlay.hide();
                      },
                      child: const SizedBox.expand(),
                    ),
                  ),
                  if (visible)
                    Positioned(
                      left:
                          widget.insets.left +
                          width *
                              selection.at
                                  .difference(widget.start)
                                  .inMicroseconds /
                              widget.end
                                  .difference(widget.start)
                                  .inMicroseconds -
                          0.5,
                      top: widget.insets.top,
                      bottom: widget.insets.bottom,
                      width: 1,
                      child: IgnorePointer(
                        child: ColoredBox(
                          key: const Key('chart-cursor-line'),
                          color: Theme.of(context).colorScheme.onSurface
                              .withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                ],
              ],
            );
          },
        ),
      );
    },
  );
}

class _TooltipPosition extends SingleChildLayoutDelegate {
  _TooltipPosition(this.pointer);
  final Offset pointer;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, math.min(260, constraints.maxWidth - 16)),
        maxHeight: math.max(0, constraints.maxHeight - 16),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = pointer.dx + 12;
    final below = pointer.dy + 16;
    final y = below + childSize.height <= size.height - 8
        ? below
        : pointer.dy - childSize.height - 12;
    return Offset(
      x.clamp(8, math.max(8, size.width - childSize.width - 8)),
      y.clamp(8, math.max(8, size.height - childSize.height - 8)),
    );
  }

  @override
  bool shouldRelayout(_TooltipPosition oldDelegate) =>
      pointer != oldDelegate.pointer;
}

/// Reads the drawn straight line, without extrapolating or bridging a null spot.
double? chartLineValueAt(List<FlSpot> spots, DateTime at) {
  final x = at.microsecondsSinceEpoch / Duration.microsecondsPerMillisecond;
  FlSpot? previous;
  for (final spot in spots) {
    if (spot.isNull()) {
      previous = null;
      continue;
    }
    if (spot.x == x) return spot.y;
    if (spot.x > x) {
      if (previous == null) return null;
      return previous.y +
          (spot.y - previous.y) * (x - previous.x) / (spot.x - previous.x);
    }
    previous = spot;
  }
  return null;
}
