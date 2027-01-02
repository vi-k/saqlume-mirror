import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

/// The carries of a block that stands on one panel, from wherever that is: the
/// cases of a block on several name the panel it is taken from.
extension WhereItStands on WindowLayout {
  /// The tab that shows [kind], or that it is stored in while none shows it;
  /// null for a block on the left or nowhere.
  SidePanel? tabOf(CompactBlockKind kind) {
    if (standsOn(kind, null)) return null;
    return tabs.keys.where((tab) => standsOn(kind, tab)).firstOrNull ??
        tabs.keys.where((tab) => tabs[tab]!.contains(kind)).firstOrNull;
  }

  /// Whether [kind] is folded on that panel.
  bool shutThere(CompactBlockKind kind, Iterable<String> shared) =>
      blockShut(kind, tabOf(kind), shared);

  WindowLayout withShutThere(CompactBlockKind kind, {required bool shut}) =>
      withBlockShut(kind, tabOf(kind), shut: shut);

  WindowLayout carriedToTab(
    CompactBlockKind kind,
    PanelTab tab, {
    CompactBlockKind? beside,
    bool before = false,
  }) =>
      carried(kind, from: tabOf(kind), to: tab, beside: beside, before: before);

  WindowLayout carriedToLeft(
    CompactBlockKind kind, {
    CompactBlockKind? beside,
    bool before = false,
  }) => carried(
    kind,
    from: tabOf(kind),
    to: null,
    beside: beside,
    before: before,
  );
}

/// The same by the window's controller.
extension CarriedFromWhereItStands on WindowController {
  void carryBlockToTab(
    CompactBlockKind kind,
    PanelTab tab, {
    CompactBlockKind? beside,
    bool before = false,
  }) => carryBlock(
    kind,
    from: layout.tabOf(kind),
    to: tab,
    beside: beside,
    before: before,
  );

  void carryBlockToLeft(
    CompactBlockKind kind, {
    CompactBlockKind? beside,
    bool before = false,
  }) => carryBlock(
    kind,
    from: layout.tabOf(kind),
    to: null,
    beside: beside,
    before: before,
  );

  void sendBlockToTab(CompactBlockKind kind, PanelTab tab) =>
      sendBlock(kind, from: layout.tabOf(kind), to: tab);
}
