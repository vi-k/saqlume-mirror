import 'package:material_ui/material_ui.dart';

import '../shared/window_measure.dart';

/// The frame of a search field as the Mac draws one: a light ground in a
/// thin rounded frame, the magnifier inside it on the left, the field after
/// it. The field itself is [child], a [TextField] with [decoration] and its
/// caret [cursorHeight] high, so that the caret stays inside the frame. The
/// field gives no `textAlignVertical`: it stands as tall as its line, and
/// the frame's row puts it in the middle. Told to centre its text, a
/// collapsed field on the Mac sets it four points low, its caret past the
/// frame: the owner's picture of 2026-11-30, «криво». The tree's filter
/// and the bar ⌘F opens over a conversation or a file share it: the owner
/// on 2026-11-30, «сделай поле поиска в беседе и файлах таким же, как
/// в файлах».
class SearchFrame extends StatelessWidget {
  const SearchFrame({super.key, required this.child});

  /// The field inside the frame.
  final Widget child;

  /// How tall the frame stands at the window's usual font size: a row of the
  /// panel and two points more.
  static const double height = 22;

  /// The air inside the frame on either side.
  static const double air = 5;

  /// The field's caret for text of [style]: two points over the letters,
  /// short of the frame's sides.
  static double cursorHeight(TextStyle? style) => (style?.fontSize ?? 12) + 2;

  /// The field's own decoration: none, the frame is the field's border;
  /// [hint] in [hintStyle] while it is empty.
  static InputDecoration decoration({String? hint, TextStyle? hintStyle}) =>
      InputDecoration.collapsed(hintText: hint, hintStyle: hintStyle);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: WindowMeasure.of(context)(height),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.04),
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(5),
      ),
      padding: const EdgeInsets.symmetric(horizontal: air),
      child: Row(
        children: [
          Icon(Icons.search, size: 13, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Expanded(child: child),
        ],
      ),
    );
  }
}
