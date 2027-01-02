import 'package:flutter/widgets.dart';

import '../marks/mark_place.dart';

/// Keeps the place the remarks of a tab go to (task 647) for as long as it is
/// the same, by [of]: made by [make] as the tab is shown, let go as it
/// leaves.
class TabMarks extends StatefulWidget {
  const TabMarks({
    super.key,
    required this.of,
    required this.make,
    required this.builder,
  });

  /// What the place is of: another makes another.
  final Object? of;

  /// The place; null where the tab's remarks have none to go to.
  final MarkPlace? Function() make;

  final Widget Function(BuildContext context, MarkPlace? place) builder;

  @override
  State<TabMarks> createState() => _TabMarksState();
}

class _TabMarksState extends State<TabMarks> {
  late MarkPlace? _place = widget.make();

  @override
  void didUpdateWidget(TabMarks old) {
    super.didUpdateWidget(old);
    if (old.of == widget.of) return;
    _place?.dispose();
    _place = widget.make();
  }

  @override
  void dispose() {
    _place?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _place);
}
