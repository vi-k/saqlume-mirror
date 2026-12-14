import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../window/window_controller.dart';
import 'tracker_book.dart';
import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_row_entries.dart' show TrackerArchiveOrder;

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
    final kinds = <TrackerTaskType?>[
      ...TrackerTaskType.values,
      if (filter.hiddenTypes.contains(null) ||
          trackerTypelessAmong(list, archive, shelf))
        null,
    ];
    return MenuAnchor(
      style: panelMenuStyle(theme),
      menuChildren: [
        for (final type in kinds)
          item(
            'tracker-filter-type-${type?.name ?? 'none'}',
            type == null
                ? words.trackerTypeNone
                : words.trackerTaskType(type.name),
            on: !filter.hiddenTypes.contains(type),
            onPressed: () => window.setTrackerTypeHidden(
              block,
              type,
              hidden: !filter.hiddenTypes.contains(type),
            ),
          ),
        if (tags.isNotEmpty) ...[
          panelMenuDivider(theme),
          for (final (tag, count) in tags)
            item(
              'tracker-filter-tag-$tag',
              '#$tag',
              on: ticked.contains(tag.toLowerCase()),
              count: count,
              onPressed: () => book.setTags(project, shelf: shelf, {
                for (final kept in filter.tags)
                  if (kept.toLowerCase() != tag.toLowerCase()) kept,
                if (!ticked.contains(tag.toLowerCase())) tag,
              }),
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
        onPressed: () {
          if (menu.isOpen) return menu.close();
          onOpen?.call();
          menu.open();
        },
      ),
    );
  }
}

/// The order of the Archive block's rows of [project] (task 136, «надо
/// сделать отдельную кнопку для сортировки», the owner's word of
/// 2026-12-14): its own button in the heading, before the funnel. Its
/// tooltip names the order in use, by the time closed or by number, and a
/// press turns it to the other, the window's to keep
/// ([WindowLayout.trackerArchiveByNumber]). Lit while by number, the order
/// not the usual one, as the funnel is while its choice is not.
class TrackerArchiveOrderButton extends StatelessWidget {
  const TrackerArchiveOrderButton({
    super.key,
    required this.project,
    required this.window,
  });

  final String project;
  final WindowController window;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: window.watch(
      (layout) => layout.trackerArchiveByNumber.contains(project),
    ),
    builder: (context, byNumber, _) => BlockAction.sign(
      key: ValueKey(TrackerShelf.archive.keyOf('tracker-archive-order')),
      sign: AgentMark(
        AgentSign.sort,
        size: 12,
        color: byNumber ? Theme.of(context).colorScheme.primary : null,
      ),
      tooltip: AppLocalizations.of(context)!.trackerArchiveOrder(
        (byNumber ? TrackerArchiveOrder.number : TrackerArchiveOrder.closed)
            .name,
      ),
      onPressed: () => window.setTrackerArchiveByNumber(project, !byNumber),
    ),
  );
}
