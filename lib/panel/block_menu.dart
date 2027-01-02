import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../window/own_panel.dart' show panelName;
import '../window/panel_act.dart';
import '../window/panel_tab.dart';
import '../window/window_controller.dart';
import '../window/window_layout.dart' show WindowLayout;
import 'block_arrangement.dart';
import 'block_colour.dart';
import 'blocks/agent_marks.dart';
import 'blocks/consumers_block.dart' show processRowChoices;
import 'compact_block.dart';
import 'hover_card.dart';

/// Hands a block's ⋯ to the block's heading: the first [CompactBlock] under
/// it, and only that one.
///
/// A block can hold blocks of its own — the charts block draws a row with no
/// history yet as one — and a ⋯ on each of them would move the block they
/// stand in. So the heading that takes it closes the slot for whatever is
/// under it. Handed down as `SectionOpener` is, and for the same reason: the
/// six blocks build their headings themselves.
///
/// The heading that takes the ⋯ is the one the block is carried by, too,
/// when its side takes blocks carried by the mouse: [carried] names the
/// block.
class BlockMenuSlot extends InheritedWidget {
  const BlockMenuSlot({
    super.key,
    required this.button,
    this.carried,
    required super.child,
  });

  final Widget? button;
  final CompactBlockKind? carried;

  static Widget? take(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BlockMenuSlot>()?.button;

  /// The block a heading under the slot carries, if it is carried at all.
  static CompactBlockKind? carriedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BlockMenuSlot>()?.carried;

  @override
  bool updateShouldNotify(BlockMenuSlot oldWidget) =>
      button != oldWidget.button || carried != oldWidget.carried;
}

/// The look of a menu of the panel: the look of the agents' menu of
/// sections, a line of small print to each item, on a desktop's scale.
/// Material's own is a phone's — a line forty-eight points tall in a label's
/// size — and the owner's word of 2026-10-19 was «выпадающее меню сейчас
/// больше подходит для телефона, а не декстопа - слишком большое».
MenuStyle panelMenuStyle(ThemeData theme) => MenuStyle(
  backgroundColor: WidgetStatePropertyAll(
    theme.colorScheme.surfaceContainerHighest,
  ),
  elevation: const WidgetStatePropertyAll(8),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  ),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4)),
  visualDensity: VisualDensity.compact,
);

/// One item of a [panelMenuStyle] menu: twenty-four points tall, as an item
/// of the menu of sections is, and taller only for a second line.
ButtonStyle panelMenuItemStyle(ThemeData theme) => MenuItemButton.styleFrom(
  minimumSize: const Size(140, 24),
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
  textStyle: theme.textTheme.bodySmall,
  iconSize: 14,
  visualDensity: VisualDensity.compact,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// How an item of a block's ⋯ lays out words longer than the room it has:
/// on another line. Only in the block's card, as a menu takes no notice of
/// it, and a menu is as wide as its widest item anyway; a card stands no
/// wider than its side lets it. See [BlockHoverCard].
const inCardOverflow = Axis.vertical;

/// What the id of a block's card starts with, the card going the way a
/// section's card goes: no section of the agents has an id like it.
const blockCardPrefix = 'block:';

/// The rule between the groups of a menu of the panel, brighter than
/// Material's faint default by the owner's word of 2026-10-19: «разделительную
/// полосу в меню почти не видно. надо сделать ярче». The colour is the card's
/// line, [panelRule], by the word of that evening: «сделай её такой же, как
/// в карточке».
Widget panelMenuDivider(ThemeData theme) =>
    Divider(height: 9, thickness: 1, color: panelRule(theme));

/// The places a block can go to, each with the words that send it there: the
/// agents' panel, a null tab, and every one of [panels] that [takes] blocks, by
/// [nameOf] and in their order, all but those it [stands] on. The design of
/// 2026-11-06, «Во вкладку …». The changes take none and are never one; nor is a
/// tab that needs what the project does not have ([WindowLayout.takesBlocks]).
List<(SidePanel?, String)> otherPanels(
  AppLocalizations words, {
  required List<SidePanel> panels,
  required String Function(SidePanel tab) nameOf,
  required bool Function(SidePanel? tab) stands,
  required bool Function(SidePanel tab) takes,
}) => [
  if (!stands(null)) (null, words.blockMenuToAgents),
  for (final tab in panels)
    if (takes(tab) && !stands(tab)) (tab, words.blockMenuToTab(nameOf(tab))),
];

/// The lengths of the list of processes, for the ⋯ of their block: a line
/// that says what is chosen, and under it a switch of [processRowChoices],
/// the one asked for now lit. «в меню процессов сделать один пункт
/// "Показывать процессов:", а на следующей строке сделать переключатель:
/// 5/7/10/15/20» (the owner, 2026-11-11); before, an item to each length,
/// which five lengths would have made the longest part of the menu. Out of
/// the heading since the owner's word of 2026-11-09, «в Процессах изменение
/// размера вынеси в меню блока».
///
/// A press leaves the menu open: the switch lights the new length as the
/// helper answers, and the owner sees it taken.
List<Widget> processRowItems(
  BuildContext context, {
  required int rows,
  required void Function(int rows) onRows,
}) {
  final words = AppLocalizations.of(context)!;
  final theme = Theme.of(context);
  final style = theme.textTheme.bodySmall;
  // The words stand where an item's words do, eight in from the ink.
  const inset = EdgeInsets.symmetric(horizontal: 8);
  // A session or a line of the settings file may ask for another length.
  final choices = [
    ...processRowChoices,
    if (!processRowChoices.contains(rows)) rows,
  ]..sort();
  return [
    Padding(
      padding: inset.copyWith(top: 4, bottom: 2),
      child: Text(words.compactProcessRowsLabel, style: style),
    ),
    Padding(
      padding: inset.copyWith(top: 2, bottom: 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: ToggleButtons(
          key: const Key('process-rows-switch'),
          isSelected: [for (final choice in choices) choice == rows],
          // The length asked for now asks for nothing.
          onPressed: actedOn(
            (index) => Act(
              OwnerAction.blockOption,
              what: ActOf.rowCount,
              place: CompactBlockKind.processes,
              count: choices[index],
            ),
            (index) {
              final choice = choices[index];
              if (choice != rows) onRows(choice);
            },
          ),
          constraints: const BoxConstraints(minHeight: 22, minWidth: 30),
          borderRadius: BorderRadius.circular(4),
          color: theme.colorScheme.onSurface,
          selectedColor: theme.colorScheme.onPrimaryContainer,
          fillColor: theme.colorScheme.primaryContainer,
          borderColor: theme.colorScheme.outline,
          selectedBorderColor: theme.colorScheme.outline,
          textStyle: style,
          children: [
            for (final choice in choices)
              Text('$choice', key: Key('process-rows-$choice')),
          ],
        ),
      ),
    ),
  ];
}

/// The ⋯ itself: what the block gives of its own ([extra]); and under them
/// to the agents' panel and to each other tab, and off this panel (task 662),
/// the block's own items first
/// by the owner's word of 2026-11-09, «в меню блоков пункты перемещения
/// вниз, а контекстные пункты наверх»; last, the block's colours
/// ([blockColourItems]). Up and down left it on the
/// owner's word of 2026-11-02, «убери в панели у блоков „Выше“ и „Ниже“»:
/// the mouse carries a block up and down. «Скрыть» left it on his word of
/// 2026-11-06 23:29, and came back by the epic of his own panels: the panel's
/// menu puts a block taken off on it again.
class BlockMenuButton extends StatelessWidget {
  const BlockMenuButton({
    super.key,
    required this.kind,
    required this.panel,
    required this.window,
    this.extra,
    this.onOpen,
  });

  final CompactBlockKind kind;

  /// Where this block stands, the left side for null: it may stand on others
  /// too, and the menu is about this one.
  final SidePanel? panel;
  final WindowController window;

  /// The block's own items, over a rule before the rest.
  final List<Widget>? extra;

  /// Told as the menu opens, before it is drawn: what an item offers may
  /// read the disk, and is asked then rather than in a build.
  final VoidCallback? onOpen;

  /// What the ⋯ offers, in order: the menu's items, and the items of the
  /// card a block that folds shows in its place — see [BlockHoverCard]. [inCard],
  /// the places it can go to scroll by themselves once there are more of them
  /// than the window is tall for (task 663): a menu scrolls whole, and the card
  /// would lose what stands under them.
  List<Widget> items(BuildContext context, {bool inCard = false}) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final item = panelMenuItemStyle(theme);
    final places = [
      for (final (tab, says) in otherPanels(
        words,
        panels: window.layout.panelsHere,
        nameOf: (tab) => panelName(words, tab, window.layout.own),
        stands: (tab) => window.layout.standsOn(kind, tab),
        takes: window.layout.takesBlocks,
      ))
        MenuItemButton(
          key: Key('block-menu-${kind.name}-to-${panelId(tab)}'),
          style: item,
          overflowAxis: inCardOverflow,
          onPressed: acted(
            Act(OwnerAction.blockMove, what: kind, to: panelAct(tab)),
            () => window.sendBlock(kind, from: panel, to: tab),
          ),
          child: Text(says),
        ),
    ];
    return [
      if (extra case final extra? when extra.isNotEmpty) ...[
        ...extra,
        panelMenuDivider(theme),
      ],
      if (!inCard)
        ...places
      else if (places.isNotEmpty)
        Flexible(
          child: SingleChildScrollView(
            key: const Key('block-card-places'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: places,
            ),
          ),
        ),
      MenuItemButton(
        key: Key('block-menu-${kind.name}-off'),
        style: item,
        overflowAxis: inCardOverflow,
        onPressed: acted(
          Act(
            OwnerAction.blockToggle,
            what: kind,
            place: panelAct(panel),
            on: false,
          ),
          () => window.setBlockOn(panel, kind, on: false),
        ),
        child: Text(words.blockMenuOff),
      ),
      if (blockColourItems(context, kind) case final colours
          when colours.isNotEmpty) ...[
        panelMenuDivider(theme),
        ...colours,
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return MenuAnchor(
      style: panelMenuStyle(theme),
      menuChildren: items(context),
      builder: (context, menu, _) => BlockAction.sign(
        key: Key('block-menu-${kind.name}'),
        sign: const AgentMark(AgentSign.more, size: 12),
        tooltip: words.blockMenuTooltip,
        act: null,
        onPressed: () {
          if (menu.isOpen) return menu.close();
          onOpen?.call();
          menu.open();
        },
      ),
    );
  }
}

/// What the heading of a block that folds shows beside the side while the
/// pointer is on it: the block's name, and under it what its ⋯ offered —
/// the block's own items and the places it can go to. In place of the ⋯, by
/// the owner's word of 2026-11-09: «меню появляется при наведении как
/// карточка в других местах». On the ground of a grey section, as the block
/// stands on one.
class BlockHoverCard extends StatelessWidget {
  const BlockHoverCard({
    super.key,
    required this.title,
    required this.items,
    this.tint,
    this.ground,
  });

  /// The block's name, which its heading may cut.
  final String title;

  /// What the ⋯ offered, as [BlockMenuButton.items] lists it.
  final List<Widget> items;

  /// The grey of the block's section, and its ground: see [cardTheme].
  final Color? tint;
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final theme = cardTheme(Theme.of(context), tint);
    // An item's words stand eight in from its ink, and the name over them
    // stands where they do.
    const itemInset = 8.0;
    return Theme(
      data: theme,
      child: HoverCardSurface(
        ground: ground,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: itemInset),
            child: Text(
              title,
              style: theme.textTheme.titleSmall,
              maxLines: pathLines,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 4),
            // As wide as the widest item, each item's ink as wide as the
            // rest: a column of buttons each its own width reads as a
            // ragged edge.
            Flexible(
              child: IntrinsicWidth(
                child: Column(
                  key: const ValueKey('block-card-items'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: items,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
