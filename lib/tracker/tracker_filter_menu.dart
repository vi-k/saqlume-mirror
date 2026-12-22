import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../window/window_controller.dart';
import 'tracker_book.dart';
import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_row_entries.dart' show TrackerArchiveOrder;
import 'tracker_row_parts.dart' show trackerTypeName;

/// The funnel of the heading of [shelf]'s block of the tracker (tasks 82
/// and 125): a menu of two groups of ticks, the kinds and the tags, the
/// tags each with how many of the block's tasks carry it. A press ticks or
/// unticks and leaves the menu open, so that several are ticked at once.
/// The kinds are the window's to keep ([WindowController]), the tags the
/// book's till the window quits ([TrackerBook.setTags]). The funnel is lit
/// while the menu hides a task; the words searched are the search line's to
/// show.
class TrackerFilterMenu extends StatelessWidget {
  const TrackerFilterMenu({
    super.key,
    required this.list,
    required this.archive,
    required this.shelf,
    required this.filter,
    required this.window,
    required this.book,
    this.onOpen,
  });

  final TrackerList list;
  final List<TrackerArchiveRow> archive;
  final TrackerShelf shelf;
  final TrackerFilter filter;
  final WindowController window;
  final TrackerBook book;

  /// The menu opens: a card beside the panel closes.
  final VoidCallback? onOpen;

  /// Whether the menu hides a task.
  static bool lit(TrackerFilter filter) =>
      filter.hiddenTypes.isNotEmpty || filter.tags.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final style = panelMenuItemStyle(theme);
    final quiet = theme.colorScheme.onSurfaceVariant;
    final project = list.project;
    final block = shelf.keyOf(project);
    Widget item(
      String key,
      String label, {
      required bool on,
      required VoidCallback onPressed,
      int? count,
    }) => MenuItemButton(
      key: ValueKey(key),
      style: style,
      closeOnActivate: false,
      // A flag unticked keeps the column, so that the words of all the
      // items start at one edge.
      leadingIcon: on
          ? AgentMark(
              AgentSign.tick,
              size: 12,
              color: theme.colorScheme.primary,
            )
          : const SizedBox(width: 12),
      trailingIcon: count == null
          ? null
          : Text(
              '$count',
              key: ValueKey('$key-count'),
              style: TextStyle(color: quiet),
            ),
      onPressed: onPressed,
      child: Text(label),
    );
    final ticked = {for (final tag in filter.tags) tag.toLowerCase()};
    final tags = [...trackerTagCounts(list, archive, shelf)];
    // A tag ticked that no task of the block carries stays, to be unticked.
    for (final tag in filter.tags) {
      if (!tags.any((shown) => shown.$1.toLowerCase() == tag.toLowerCase())) {
        tags.add((tag, 0));
      }
    }
    // A key hidden that the project no longer offers keeps its item while
    // it is hidden, as a tag ticked that no task carries: else its tasks
    // would not come back (task 424).
    final offered = trackerTypeChoices(list.workflow);
    final kinds = <TrackerTypeKey?>[
      ...offered,
      for (final type in filter.hiddenTypes)
        if (type != null && !offered.contains(type)) type,
      if (filter.hiddenTypes.contains(null) ||
          trackerTypelessAmong(list, archive, shelf))
        null,
    ];
    return MenuAnchor(
      style: panelMenuStyle(theme),
      menuChildren: [
        for (final type in kinds)
          item(
            'tracker-filter-type-${type?.key ?? 'none'}',
            type == null
                ? words.trackerTypeNone
                : trackerTypeName(words, list.workflow, type),
            on: !filter.hiddenTypes.contains(type),
            onPressed: acted(
              Act(
                OwnerAction.trackerView,
                what: ActOf.filterType,
                toType: type,
                on: filter.hiddenTypes.contains(type),
                place: shelf,
              ),
              () => window.setTrackerTypeHidden(
                block,
                type,
                hidden: !filter.hiddenTypes.contains(type),
              ),
            )!,
          ),
        if (tags.isNotEmpty) ...[
          panelMenuDivider(theme),
          for (final (tag, count) in tags)
            item(
              'tracker-filter-tag-$tag',
              '#$tag',
              on: ticked.contains(tag.toLowerCase()),
              count: count,
              onPressed: acted(
                Act(
                  OwnerAction.trackerView,
                  what: ActOf.filterTag,
                  place: shelf,
                ),
                () => book.setTags(project, shelf: shelf, {
                  for (final kept in filter.tags)
                    if (kept.toLowerCase() != tag.toLowerCase()) kept,
                  if (!ticked.contains(tag.toLowerCase())) tag,
                }),
              )!,
            ),
        ],
      ],
      builder: (context, menu, _) => BlockAction.sign(
        key: ValueKey(shelf.keyOf('tracker-filter')),
        sign: AgentMark(
          AgentSign.funnel,
          size: 12,
          color: lit(filter) ? theme.colorScheme.primary : null,
        ),
        tooltip: words.trackerFilterTip,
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

/// The order of the Archive block's rows of [project] (task 136): its own
/// button in the heading, before the funnel («надо сделать отдельную кнопку
/// для сортировки»), whose menu names both orders, by the time closed and
/// by number, the one in use ticked («сделай меню для кнопки. сейчас
/// непонятно, какой режим включается», the owner's words of 2026-12-14). A
/// press on one stands the rows so and closes the menu; the window keeps it
/// ([WindowLayout.trackerArchiveByNumber]). The button is lit while by
/// number, the order not the usual one, as the funnel is while its choice
/// is not.
class TrackerArchiveOrderButton extends StatelessWidget {
  const TrackerArchiveOrderButton({
    super.key,
    required this.project,
    required this.window,
    this.onOpen,
  });

  final String project;
  final WindowController window;

  /// The menu opens: a card beside the panel closes.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: window.watch(
      (layout) => layout.trackerArchiveByNumber.contains(project),
    ),
    builder: (context, byNumber, _) {
      final words = AppLocalizations.of(context)!;
      final theme = Theme.of(context);
      final style = panelMenuItemStyle(theme);
      return MenuAnchor(
        style: panelMenuStyle(theme),
        menuChildren: [
          for (final (order, number) in [
            (TrackerArchiveOrder.closed, false),
            (TrackerArchiveOrder.number, true),
          ])
            MenuItemButton(
              key: ValueKey('tracker-archive-order-${order.name}'),
              style: style,
              leadingIcon: byNumber == number
                  ? AgentMark(
                      AgentSign.tick,
                      size: 12,
                      color: theme.colorScheme.primary,
                    )
                  : const SizedBox(width: 12),
              onPressed: acted(
                Act(
                  OwnerAction.trackerView,
                  what: ActOf.archiveOrder,
                  to: order,
                ),
                () => window.setTrackerArchiveByNumber(project, number),
              ),
              child: Text(words.trackerArchiveOrder(order.name)),
            ),
        ],
        builder: (context, menu, _) => BlockAction.sign(
          key: ValueKey(TrackerShelf.archive.keyOf('tracker-archive-order')),
          sign: AgentMark(
            AgentSign.sort,
            size: 12,
            color: byNumber ? theme.colorScheme.primary : null,
          ),
          tooltip: words.trackerArchiveOrderTip,
          act: null,
          onPressed: () {
            if (menu.isOpen) return menu.close();
            onOpen?.call();
            menu.open();
          },
        ),
      );
    },
  );
}
