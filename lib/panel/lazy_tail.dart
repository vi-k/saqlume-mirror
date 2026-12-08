import 'package:flutter/widgets.dart';

import 'block_fold.dart';

/// The end of a list drawn a part at a time, and what asks for the next
/// part: under the rows drawn so far, taking no room, it calls [onNear] once
/// its place comes within [reach] of the bottom of the scrolled view it
/// stands in — before the owner sees the rows end.
///
/// The owner's word of 2026-11-09 on the changes and the commits of the Git
/// block: «выводи их без ограничений, но с ленивой подгрузкой». The block
/// draws its first part and stands this under it; [onNear] draws more, or
/// asks git for more, and the list grows by [length]. Under a folded block
/// nothing is read, so it asks nothing. With no scrolled view around it, it
/// asks at once: all of the list is in sight.
class LazyTail extends StatefulWidget {
  const LazyTail({super.key, required this.length, required this.onNear});

  /// How long the list above is now: once it grows, [onNear] may be called
  /// again.
  final int length;

  /// Draw, or ask, the next part of the list.
  final VoidCallback onNear;

  /// How far under the bottom of the view the place counts as near: some
  /// twenty rows, so that scrolling does not reach the end before the next
  /// part.
  static const double reach = 400;

  @override
  State<LazyTail> createState() => _LazyTailState();
}

class _LazyTailState extends State<LazyTail> {
  ScrollPosition? _position;

  /// Whether [LazyTail.onNear] was called for the [LazyTail.length] it has.
  bool _told = false;

  bool _folded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _position) return;
    _position?.removeListener(_soon);
    _position = position?..addListener(_soon);
  }

  @override
  void didUpdateWidget(LazyTail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.length != oldWidget.length) _told = false;
  }

  @override
  void dispose() {
    _position?.removeListener(_soon);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _folded = BlockFold.take(context)?.folded ?? false;
    // Where it stands is known after the layout.
    _soon();
    return const SizedBox.shrink();
  }

  /// After the frame: a scroll moves the rows in the layout to come, and
  /// where the place stands now is where it stood before.
  /// One a frame, however many times the scroll moved in it.
  void _soon() {
    if (_waiting) return;
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      _check();
    });
  }

  bool _waiting = false;

  void _check() {
    if (!mounted || _told || _folded) return;
    final place = context.findRenderObject();
    if (place is! RenderBox || !place.attached || !place.hasSize) return;
    final view = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (view is RenderBox && view.attached && view.hasSize) {
      final top = place.localToGlobal(Offset.zero, ancestor: view).dy;
      if (top > view.size.height + LazyTail.reach) return;
    }
    _told = true;
    widget.onNear();
  }
}
