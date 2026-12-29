import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../shared/window_measure.dart';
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
/// поле». A field no task of the block has now keeps its group while it
/// hides a period ([_withChosen]). In progress has the periods alone (task
/// 448). A press ticks or unticks and leaves the menu
/// open, so that several are ticked at once.
/// The kinds are the window's to keep ([WindowController]), the tags the
/// book's till the window quits ([TrackerBook.setTags]). The funnel is lit
/// while the menu hides a task; the words searched are the search line's to
/// show. With [hidden] the sign carries how many tasks the filter hides, the
/// words in its tooltip: In progress's heading has no room for them.
class TrackerFilterMenu extends StatelessWidget {
  const TrackerFilterMenu({
    super.key,
    required this.list,
    required this.archive,
    required this.shelf,
    required this.filter,
    required this.window,
    required this.book,
    this.waits,
    this.hidden = 0,
    this.onOpen,
  });

  final TrackerList list;
  final List<TrackerArchiveRow> archive;
  final TrackerShelf shelf;
  final TrackerFilter filter;
  final WindowController window;
  final TrackerBook book;

  /// Which tasks In progress holds as waiting for the owner.
  final TrackerWaits? waits;

  /// How many tasks the filter hides, when the sign is to say it.
  final int hidden;

  /// The menu opens: a card beside the panel closes.
  final VoidCallback? onOpen;

  /// Whether In progress has the funnel: with no kinds and no tags, only
  /// while its tasks have a date field or it hides a period.
  static bool showsInProgress(
    TrackerList list,
    List<TrackerArchiveRow> archive,
    TrackerFilter filter, {
    required TrackerWaits waits,
  }) =>
      lit(filter) ||
      _dateFields(list, archive, TrackerShelf.working, waits).isNotEmpty;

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
      child: Semantics(checked: on, child: Text(label)),
    );
    final daysOnly = shelf == TrackerShelf.working;
    final ticked = {for (final tag in filter.tags) tag.toLowerCase()};
    final tags = [if (!daysOnly) ...trackerTagCounts(list, archive, shelf)];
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
      if (!daysOnly) ...[
        ...offered,
        for (final type in filter.hiddenTypes)
          if (type != null && !offered.contains(type)) type,
        if (filter.hiddenTypes.contains(null) ||
            trackerTypelessAmong(list, archive, shelf))
          null,
      ],
    ];
    // The Archive has no periods ([trackerPeriodsOf]).
    final fields = shelf == TrackerShelf.archive
        ? const <({String key, String name})>[]
        : _withChosen(list, _dateFields(list, archive, shelf, waits), [
            for (final MapEntry(:key, value: hidden)
                in filter.hiddenPeriods.entries)
              if (hidden.isNotEmpty) key,
          ]);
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
        waits: waits,
      );
      return [
        for (final each in TrackerDatePeriod.values)
          period(field, each, counts),
      ];
    }

    return MenuAnchor(
      style: panelMenuStyle(theme),
      menuChildren: WindowSized.all([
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
          if (!daysOnly) panelMenuDivider(theme),
          MenuItemButton(
            key: ValueKey('tracker-filter-periods-${field.key}'),
            style: style,
            onPressed: null,
            child: Text(field.name, style: TextStyle(color: quiet)),
          ),
          ...periods(field.key),
        ] else if (fields.isNotEmpty) ...[
          if (!daysOnly) panelMenuDivider(theme),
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
      ]),
      builder: (context, menu, _) => BlockAction.sign(
        key: ValueKey(shelf.keyOf('tracker-filter')),
        sign: AgentMark(
          AgentSign.funnel,
          size: 12,
          color: lit(filter) ? theme.colorScheme.primary : null,
        ),
        count: hidden > 0 ? hidden : null,
        tooltip: hidden > 0
            ? '${words.trackerFilterTip} ${words.trackerBlockHidden(hidden)}'
            : words.trackerFilterTip,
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

/// The date fields of the tasks of [shelf]'s block ([trackerTypesAmong]), by
/// their keys and names.
List<({String key, String name})> _dateFields(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf,
  TrackerWaits? waits,
) =>
    TrackerDateFields.of(list.workflow)
        .inBlock(trackerTypesAmong(list, archive, shelf, waits: waits));

/// [fields] and after them those of the keys [chosen] they lack, which the
/// block hides or stands by though none of its tasks has them now: else the
/// owner could not take the choice back. Each by its name in the project
/// (task 448), by its key when no type has it.
List<({String key, String name})> _withChosen(
  TrackerList list,
  List<({String key, String name})> fields,
  Iterable<String> chosen,
) {
  final dates = TrackerDateFields.of(list.workflow);
  return [
    ...fields,
    for (final key in chosen)
      if (!fields.any((field) => field.key == key))
        (key: key, name: dates.nameOf(key) ?? key),
  ];
}

/// The order of the rows of [shelf]'s block of [list] (tasks 136 and 425):
/// its own button in the heading, before the funnel («надо сделать
/// отдельную кнопку для сортировки»), whose menu names each order, the one
/// in use ticked («сделай меню для кнопки. сейчас непонятно, какой режим
/// включается», the owner's words of 2026-12-14): by number; in the Archive
/// by the time closed too; and by each date field of the block's tasks'
/// types, named as the type file names it ([TrackerDateFields.inBlock]). A
/// field chosen that no task of the block has now keeps its item
/// ([_withChosen]), else the block would stand by it unseen. A press on one stands the rows so and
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
    this.waits,
    this.onOpen,
  });

  final TrackerList list;
  final List<TrackerArchiveRow> archive;
  final TrackerShelf shelf;
  final WindowController window;

  /// Which tasks In progress holds as waiting for the owner.
  final TrackerWaits? waits;

  /// The menu opens: a card beside the panel closes.
  final VoidCallback? onOpen;

  /// Whether [shelf]'s block of [list] has the button.
  static bool shows(
    WindowLayout layout,
    TrackerList list,
    List<TrackerArchiveRow> archive,
    TrackerShelf shelf, {
    TrackerWaits? waits,
  }) =>
      shelf == TrackerShelf.archive ||
      layout.trackerRowOrder.containsKey(shelf.keyOf(list.project)) ||
      _dateFields(list, archive, shelf, waits).isNotEmpty;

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
      final fields = _withChosen(
        list,
        _dateFields(list, archive, shelf, waits),
        [if (order case TrackerRowOrderByDay(:final key)) key],
      );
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
        child: Semantics(
          inMutuallyExclusiveGroup: true,
          checked: order == to,
          child: Text(label),
        ),
      );
      return MenuAnchor(
        style: panelMenuStyle(theme),
        menuChildren: WindowSized.all([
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
        ]),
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
