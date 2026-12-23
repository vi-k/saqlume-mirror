import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../window/window_controller.dart';
import '../window/window_layout.dart';
import 'tracker_book.dart';
import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_row_entries.dart' show TrackerRowOrder, TrackerRowOrderByDay;
import 'tracker_row_parts.dart' show trackerTypeName;
import 'tracker_rows.dart' show trackerRowOrderOf;

/// The funnel of the heading of [shelf]'s block of the tracker (tasks 82
/// and 125): a menu of groups of ticks, the kinds and the tags, the tags
/// each with how many of the block's tasks carry it, then the periods of
/// each date field of the block's types (task 425), each with how many of
/// the block's tasks it holds ([trackerPeriodCounts]), none in the Archive:
/// one field's group under its name in the menu itself, two and more each
/// its own submenu by its name, «и воронка не растёт на пять галочек на
/// поле». A field's key that no type has now keeps its group, by its key,
/// while it hides a period. A press ticks or unticks and leaves the menu
/// open, so that several are ticked at once.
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
      filter.hiddenTypes.isNotEmpty ||
      filter.tags.isNotEmpty ||
      filter.hiddenPeriods.values.any((periods) => periods.isNotEmpty);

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
    // The Archive has no periods ([trackerPeriodsOf]).
    final fields = shelf == TrackerShelf.archive
        ? const <({String key, String name})>[]
        : [
            ...TrackerDateFields.of(list.workflow)
                .inBlock(trackerTypesAmong(list, archive, shelf)),
          ];
    for (final MapEntry(:key, value: hidden) in filter.hiddenPeriods.entries) {
      if (hidden.isNotEmpty && !fields.any((field) => field.key == key)) {
        fields.add((key: key, name: key));
      }
    }
    Widget period(
      String field,
      TrackerDatePeriod period,
      Map<TrackerDatePeriod, int> counts,
    ) {
      final hidden = filter.hiddenPeriods[field]?.contains(period) ?? false;
      return item(
        'tracker-filter-period-$field-${period.name}',
        words.trackerDatePeriod(period.name),
        on: !hidden,
        count: counts[period],
        onPressed: acted(
          Act(
            OwnerAction.trackerView,
            what: ActOf.filterPeriod,
            to: period,
            on: hidden,
            place: shelf,
          ),
          () => window.setTrackerPeriodHidden(
            block,
            field,
            period,
            hidden: !hidden,
          ),
        )!,
      );
    }

    List<Widget> periods(String field) {
      final counts = trackerPeriodCounts(
        list,
        archive,
        shelf,
        field,
        dates: filter.dates,
        today: filter.today,
      );
      return [
        for (final each in TrackerDatePeriod.values)
          period(field, each, counts),
      ];
    }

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
        if (fields case [final field]) ...[
          panelMenuDivider(theme),
          MenuItemButton(
            key: ValueKey('tracker-filter-periods-${field.key}'),
            style: style,
            onPressed: null,
            child: Text(field.name, style: TextStyle(color: quiet)),
          ),
          ...periods(field.key),
        ] else if (fields.isNotEmpty) ...[
          panelMenuDivider(theme),
          for (final field in fields)
            SubmenuButton(
              key: ValueKey('tracker-filter-periods-${field.key}'),
              style: style,
              menuStyle: panelMenuStyle(theme),
              leadingIcon: const SizedBox(width: 12),
              menuChildren: periods(field.key),
              child: Text(field.name),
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

/// The order of the rows of [shelf]'s block of [list] (tasks 136 and 425):
/// its own button in the heading, before the funnel («надо сделать
/// отдельную кнопку для сортировки»), whose menu names each order, the one
/// in use ticked («сделай меню для кнопки. сейчас непонятно, какой режим
/// включается», the owner's words of 2026-12-14): by number; in the Archive
/// by the time closed too; and by each date field of the block's tasks'
/// types, named as the type file names it ([TrackerDateFields.inBlock]). A
/// key chosen that no type has now keeps its item, by its key, else the
/// block would stand by it unseen. A press on one stands the rows so and
/// closes the menu; the window keeps it ([WindowLayout.trackerRowOrder],
/// [WindowLayout.trackerArchiveByNumber]). The button is lit while the
/// order is not the block's usual one, as the funnel is while its choice is
/// not. A block other than the Archive with no date field and none chosen
/// has no button: by number is all it has ([shows]).
class TrackerRowOrderButton extends StatelessWidget {
  const TrackerRowOrderButton({
    super.key,
    required this.list,
    required this.archive,
    required this.shelf,
    required this.window,
    this.onOpen,
  });

  final TrackerList list;
  final List<TrackerArchiveRow> archive;
  final TrackerShelf shelf;
  final WindowController window;

  /// The menu opens: a card beside the panel closes.
  final VoidCallback? onOpen;

  /// The date fields the menu offers, by their keys and names.
  static List<({String key, String name})> _fields(
    TrackerList list,
    List<TrackerArchiveRow> archive,
    TrackerShelf shelf,
  ) =>
      TrackerDateFields.of(list.workflow)
          .inBlock(trackerTypesAmong(list, archive, shelf));

  /// Whether [shelf]'s block of [list] has the button.
  static bool shows(
    WindowLayout layout,
    TrackerList list,
    List<TrackerArchiveRow> archive,
    TrackerShelf shelf,
  ) =>
      shelf == TrackerShelf.archive ||
      layout.trackerRowOrder.containsKey(shelf.keyOf(list.project)) ||
      _fields(list, archive, shelf).isNotEmpty;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: window.watch(
      (layout) => trackerRowOrderOf(layout, list.project, shelf),
    ),
    builder: (context, order, _) {
      final words = AppLocalizations.of(context)!;
      final theme = Theme.of(context);
      final style = panelMenuItemStyle(theme);
      final project = list.project;
      final block = shelf.keyOf(project);
      final archived = shelf == TrackerShelf.archive;
      final fields = _fields(list, archive, shelf);
      if (order case TrackerRowOrderByDay(:final key)
          when !fields.any((field) => field.key == key)) {
        fields.add((key: key, name: key));
      }
      final usual = archived
          ? TrackerRowOrder.byClosed
          : TrackerRowOrder.byNumber;
      Widget item(
        String key,
        String label, {
        required TrackerRowOrder to,
        required VoidCallback onPressed,
      }) => MenuItemButton(
        key: ValueKey(key),
        style: style,
        leadingIcon: order == to
            ? AgentMark(
                AgentSign.tick,
                size: 12,
                color: theme.colorScheme.primary,
              )
            : const SizedBox(width: 12),
        onPressed: acted(
          Act(
            OwnerAction.trackerView,
            what: ActOf.rowOrder,
            to: to.word,
            place: shelf,
          ),
          onPressed,
        ),
        child: Text(label),
      );
      return MenuAnchor(
        style: panelMenuStyle(theme),
        menuChildren: [
          for (final (to, byNumber) in [
            if (archived) (TrackerRowOrder.byClosed, false),
            (TrackerRowOrder.byNumber, true),
          ])
            item(
              'tracker-row-order-${to.word.name}',
              words.trackerArchiveOrder(to.word.name),
              to: to,
              onPressed: () {
                window.setTrackerRowOrder(block, null);
                if (archived) {
                  window.setTrackerArchiveByNumber(project, byNumber);
                }
              },
            ),
          for (final field in fields)
            item(
              'tracker-row-order-day-${field.key}',
              field.name,
              to: TrackerRowOrderByDay(field.key),
              onPressed: () => window.setTrackerRowOrder(block, field.key),
            ),
        ],
        builder: (context, menu, _) => BlockAction.sign(
          key: ValueKey(shelf.keyOf('tracker-row-order')),
          sign: AgentMark(
            AgentSign.sort,
            size: 12,
            color: order == usual ? null : theme.colorScheme.primary,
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
