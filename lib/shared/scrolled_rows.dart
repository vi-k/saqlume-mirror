import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The row at the top of each scrolled list, before every row takes another
/// height: a list keeps its offset in points, and would go on from another
/// row (task 565).
final class ScrolledRows {
  ScrolledRows._(this._places);

  /// The lists under [root] as they are laid out now, those scrolled away
  /// from their top; none under a widget [skips] names.
  factory ScrolledRows.under(
    Element root, {
    required bool Function(Widget widget) skips,
  }) {
    final places = <_Place>[];
    void visit(Element element) {
      if (skips(element.widget)) return;
      if (element case StatefulElement(:final ScrollableState state)) {
        if (_placeOf(state) case final place?) places.add(place);
      }
      element.visitChildren(visit);
    }

    root.visitChildren(visit);
    return ScrolledRows._(places);
  }

  final List<_Place> _places;

  static _Place? _placeOf(ScrollableState list) {
    if (list.axisDirection != AxisDirection.down) return null;
    final position = list.position;
    if (!position.hasPixels ||
        !position.hasContentDimensions ||
        position.pixels <= position.minScrollExtent) {
      return null;
    }
    final window = list.context.findRenderObject();
    if (window is! RenderBox || !window.attached || !window.hasSize) {
      return null;
    }
    final row = _rowAtTop(window, window, inside: false);
    if (row == null) return null;
    return (list: list, row: row, past: -_topOf(row, window) / row.size.height);
  }

  static double _topOf(RenderBox row, RenderBox window) =>
      row.localToGlobal(Offset.zero, ancestor: window).dy;

  /// The least box under [node] that crosses the top of [window], of those
  /// [inside] what scrolls there.
  static RenderBox? _rowAtTop(
    RenderObject node,
    RenderBox window, {
    required bool inside,
  }) {
    RenderBox? found;
    final within = inside || node is RenderAbstractViewport;
    node.visitChildren((child) {
      if (found != null) return;
      if (child is! RenderBox) {
        found = _rowAtTop(child, window, inside: within);
        return;
      }
      if (!child.hasSize) return;
      final top = _topOf(child, window);
      if (top > 0.5 || top + child.size.height <= 0.5) return;
      // A list inside a row scrolls by itself: the row is what stands here.
      final nested = within && child is RenderAbstractViewport;
      found = nested ? null : _rowAtTop(child, window, inside: within);
      if (within) found ??= child;
    });
    return found;
  }

  /// Scrolls each list, laid out anew, to the row it stood at. One the owner
  /// moves meanwhile is left to them, and one whose row is gone stays.
  void putBack() {
    for (final (:list, :row, :past) in _places) {
      if (!list.mounted || !row.attached || !row.hasSize) continue;
      final position = list.position;
      final window = list.context.findRenderObject();
      if (window is! RenderBox ||
          !position.hasContentDimensions ||
          position.isScrollingNotifier.value) {
        continue;
      }
      final to =
          (position.pixels + _topOf(row, window) + past * row.size.height)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      if ((to - position.pixels).abs() >= 0.5) position.jumpTo(to);
    }
  }
}

/// How much of [row]'s height stood [past] the top of [list], as a share.
typedef _Place = ({ScrollableState list, RenderBox row, double past});
