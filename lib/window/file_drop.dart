import 'package:flutter/widgets.dart';

/// Files dragged from the Finder and let go over [child]: the host's window
/// takes the drag ([MainFlutterWindow]) and says the files and where they
/// were let go ([FileDrop.drop]); the innermost [FileDrop] under that point
/// takes them.
class FileDrop extends StatefulWidget {
  const FileDrop({super.key, required this.onDrop, required this.child});

  /// The files let go, by their whole paths, in the order the Finder gave.
  final ValueChanged<List<String>> onDrop;

  final Widget child;

  static final _shown = <_FileDropState>{};

  /// Gives [paths] to the innermost [FileDrop] at [at], in the window's
  /// logical pixels from its top left; false when there is none.
  static bool drop(List<String> paths, Offset at) {
    _FileDropState? taker;
    var least = double.infinity;
    for (final state in _shown) {
      final box = state.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      final area = rect.width * rect.height;
      // The innermost: the least that holds the point.
      if (rect.contains(at) && area < least) {
        taker = state;
        least = area;
      }
    }
    if (taker == null || paths.isEmpty) return false;
    taker.widget.onDrop(paths);
    return true;
  }

  @override
  State<FileDrop> createState() => _FileDropState();
}

class _FileDropState extends State<FileDrop> {
  @override
  void initState() {
    super.initState();
    FileDrop._shown.add(this);
  }

  @override
  void dispose() {
    FileDrop._shown.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
