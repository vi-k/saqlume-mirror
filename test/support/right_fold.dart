import 'package:saqlume/window/window_layout.dart';

/// The right panel folded for a case the way the window folds it: the
/// button of the tab open where the centre is, pressed.
extension RightFold on WindowLayout {
  /// The same layout with the right panel [folded], or open, where the
  /// centre is, the tab remembered there kept; this layout when it is so
  /// already.
  WindowLayout foldedRight({bool folded = true}) {
    final now = memoryAt(world: true);
    return now.folded == folded ? this : toggledTab(now.tab, world: true);
  }
}
