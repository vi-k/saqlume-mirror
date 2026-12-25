import 'dart:async';

import '../app/app_controller.dart';
import '../window/window_controller.dart';
import 'block_arrangement.dart';

/// Whether the owner left the block of [kind] folded: a project's block in
/// the project in the centre, by the layout of [window]; a block of the
/// machine by the helper's settings, one for every project. Without a
/// [window], as for a side drawn alone in a case, every block by the
/// settings.
bool blockLeftFolded(
  AppController controller,
  WindowController? window,
  CompactBlockKind kind,
) {
  final shared = controller.settings.compactFolded;
  return window?.layout.blockShut(kind, shared) ?? blockFolded(shared, kind);
}

/// The block of [kind] folded, or opened, where [blockLeftFolded] reads it.
/// The panel draws the helper's fold from the press on, and a refusal takes
/// it back: see [AppController.setPanelFold].
void leaveBlockFolded(
  AppController controller,
  WindowController? window,
  CompactBlockKind kind, {
  required bool folded,
}) {
  if (window != null && blockOfProject(kind)) {
    window.setBlockShut(kind, shut: folded);
    return;
  }
  for (final asked in blockFoldsAsked(kind, folded: folded)) {
    unawaited(controller.setPanelFold(asked.name, folded: asked.folded));
  }
}
