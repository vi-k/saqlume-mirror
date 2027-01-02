import '../app/action_log.dart';
import 'panel_tab.dart';
import 'window_layout.dart' show WindowSide;

/// What the journal of the owner's actions calls [panel], the left side for
/// null: a panel of the owner's by one word for all of them, for its name is
/// their own.
Enum panelAct(SidePanel? panel) => switch (panel) {
  null => WindowSide.left,
  final PanelTab tab => tab,
  OwnPanel() => ActOf.ownPanel,
};
