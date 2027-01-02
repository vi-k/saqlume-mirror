import 'dart:async';

import '../app/app_controller.dart';
import '../window/panel_tab.dart';
import '../window/window_controller.dart';
import '../window/window_layout.dart' show WindowLayout;
import 'block_arrangement.dart';

/// Whether the block of [kind] stands folded on [panel], the left side for
/// null, by the layout of [window] ([WindowLayout.blockShut]). Without a
/// [window], as for a side drawn alone in a case, by the helper's settings.
bool blockLeftFolded(
  AppController controller,
  WindowController? window,
  CompactBlockKind kind,
  SidePanel? panel,
) {
  final shared = controller.settings.compactFolded;
  return window?.layout.blockShut(kind, panel, shared) ??
      blockFolded(shared, kind);
}

/// Whether the block of [kind] draws anything where it stands: the main
/// checkout's files are none while the session works in that checkout itself,
/// which [mainBeside] says, and the device queues while nobody holds a device —
/// the owner's «Только когда ими пользуются» (task 547). The runs stand always
/// and say that there are none.
bool blockShows(
  AppController controller,
  CompactBlockKind kind, {
  required bool mainBeside,
}) => switch (kind) {
  CompactBlockKind.mainFiles => mainBeside,
  CompactBlockKind.deviceQueues => controller.deviceQueuesShown,
  CompactBlockKind.outsideQueues => controller.outsideQueuesShown,
  _ => true,
};

/// Whether a block of a side of [blocks] may be made tall: there is another
/// whose room it would take, the queues of the project among them when
/// [queues] says they show. The agents are none: they take what they need as
/// before.
bool blocksOfferTall(
  Iterable<CompactBlockKind> blocks, {
  required bool Function(CompactBlockKind kind) shows,
  bool queues = false,
}) =>
    blocks.where((kind) => !blockIsPinned(kind) && shows(kind)).length +
        (queues ? 1 : 0) >
    1;

/// The block that has the whole height of a side of [blocks], but for the
/// headings of the others: [named], the one the layout names, while it stands
/// there with something to show and beside another. The name stays otherwise:
/// the main checkout's files, gone while the session works there, come back
/// tall. The panel draws by it, and the window asks by it what the panel
/// drew.
CompactBlockKind? tallShown(
  CompactBlockKind? named,
  Iterable<CompactBlockKind> blocks, {
  required bool Function(CompactBlockKind kind) shows,
  bool queues = false,
}) =>
    named != null &&
        blocks.contains(named) &&
        shows(named) &&
        blocksOfferTall(blocks, shows: shows, queues: queues)
    ? named
    : null;

/// The block of [kind] folded, or opened, on [panel], where [blockLeftFolded]
/// reads it. Without a [window] the helper keeps the fold, which the panel
/// draws from the press on, and a refusal takes it back: see
/// [AppController.setPanelFold].
void leaveBlockFolded(
  AppController controller,
  WindowController? window,
  CompactBlockKind kind,
  SidePanel? panel, {
  required bool folded,
}) {
  if (window != null) {
    window.setBlockShut(kind, panel, shut: folded);
    return;
  }
  for (final asked in blockFoldsAsked(kind, folded: folded)) {
    unawaited(controller.setPanelFold(asked.name, folded: asked.folded));
  }
}
