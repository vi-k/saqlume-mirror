import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_scope.dart' show Same;
import '../console/held_plates.dart';
import '../console/held_view_tabs.dart';
import '../console/session_words.dart' show HeldTask;
import '../core/model/held_view.dart';
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/blocks/agents_block.dart' show markCalling;
import '../panel/blocks/section_colours.dart';
import '../panel/blocks/tracker_routine_block.dart' show routineStateOf;
import '../panel/compact_block.dart' show BlockFoldMark;
import '../shared/app_buttons.dart' show HoverGround, PlainPress;
import '../shared/path_names.dart';
import '../shared/window_measure.dart';
import '../window/project_page_layout.dart';
import 'tracker_book.dart';
import 'tracker_done.dart';
import 'tracker_filter.dart';
import 'tracker_item_block.dart' show routineBlockOf;
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerRefusalReason;
import 'tracker_pill.dart';
import 'tracker_plate_turns.dart';
import 'tracker_row_entries.dart';
import 'tracker_row_parts.dart' show trackerQuiet;
import 'tracker_sessions.dart' show trackerHeardLive;
import 'tracker_stage_actions.dart' show trackerToDecide;
import 'tracker_stage_pills.dart';
import 'tracker_task_view.dart' show TrackerHeld, trackerItemHeld;

/// Which groups of an epic's tasks are folded where its plates stand
/// ([TrackerPlates]), and what a press on a group's row does.
typedef TrackerPlateFolds = ({
  bool Function(TrackerEpicGroup group, int epic) isFolded,
  void Function(TrackerEpicGroup group, int epic, {required bool folded})
  onFold,
});

/// The folds of the tab «In progress» of a project's page, which the tab
/// «Tasks» of an epic's shares (task 539).
TrackerPlateFolds trackerPageFolds(
  ProjectPageLayout page,
  void Function(ProjectPageLayout Function(ProjectPageLayout page)) onPage,
) => (
  isFolded: page.isFolded,
  onFold: (group, epic, {required folded}) =>
      onPage((page) => page.withFolded(group, epic, folded: folded)),
);

/// A plate of an item, and the key of the item ([HeldKeyed.stages]).
typedef TrackerPlate = ({GlobalKey item, Widget plate});

/// The plates the tasks of the tracker of [project] stand on in the centre,
/// drawn for one build: the tab «In progress» of a project's page (task
/// 532) and the tab «Tasks» of an epic's (task 539) draw through it, so
/// that a change of one is a change of the other: «выполняемые задачи
/// показывать ровно так, как на странице "В работе" проекта, т.е.
/// последующие правки одной из них сразу переходят на другую» (the owner,
/// 2026-12-26).
class TrackerPlates {
  TrackerPlates(
    this.context, {
    required this.book,
    required this.project,
    required this.list,
    required this.view,
    required this.folds,
    required this.onOpen,
    required this.onAddress,
    required this.steps,
    required this.stages,
    required this.turns,
  }) : words = AppLocalizations.of(context)!,
       theme = Theme.of(context);

  final BuildContext context;
  final AppLocalizations words;
  final ThemeData theme;
  final TrackerBook book;

  /// The project's folder, absolute, and its tracker as read.
  final String project;
  final TrackerList list;

  /// The view of the plates and the groups folded.
  final HeldView view;
  final TrackerPlateFolds folds;

  /// Shows an item.
  final ValueChanged<TrackerItem> onOpen;

  /// Opens the page a number of an item's fields names (task 602).
  final ValueChanged<Uri> onAddress;

  /// What the session of an item does now, by the item's number
  /// (`trackerSteps`).
  final Map<int, String> steps;

  /// The key each item's stages are read under, by its folder: the tab's
  /// own, kept while the item stands there, so that a turn of the view does
  /// not read it again.
  final Map<String, GlobalKey> stages;

  /// How the plates turn from one view to another: the board's own.
  final TrackerPlateTurns turns;

  /// The folders of the items drawn.
  final _drawn = <String>{};

  /// Lets go the keys of the items not drawn, once all are.
  void settle() => stages.removeWhere((folder, _) => !_drawn.contains(folder));

  /// [item] as a plate draws it, or [row] of the archive, on a
  /// plate of the colour of [block]. One the owner may go on with says so in
  /// place of «open», as its row of the block does ([trackerMayGoOn]).
  HeldKeyed held(
    TrackerItem item, {
    required CompactBlockKind block,
    TrackerArchiveRow? row,
  }) {
    _drawn.add(item.folder);
    final TrackerHeld held = trackerItemHeld(
      words,
      book,
      project,
      item,
      row: row,
      values: WindowValues.of(context),
    );
    final goesOn = row == null && trackerMayGoOn(item);
    Widget mayGoOn({bool flush = false}) => TrackerPill(
      words: words.trackerMayGoOnPill,
      colour: markCalling(Theme.of(context).brightness),
      onPlate: true,
      flush: flush,
    );
    final HeldTask task = (
      kind: held.kind,
      type: held.type,
      workflow: held.workflow,
      routine: held.routine,
      routineKind: held.routineKind,
      number: held.number,
      fields: held.fields,
      title: held.title,
      ref: held.ref,
      state: goesOn ? words.trackerMayGoOnPill.toLowerCase() : held.state,
      pill: goesOn ? (_) => mayGoOn() : held.pill,
      lineState: goesOn ? (_) => mayGoOn(flush: true) : held.lineState,
      calling: held.calling,
      plainWork: !goesOn && held.plainWork,
      block: block,
      open: () => onOpen(item),
      onAddress: onAddress,
      stages: held.stages,
      progress: held.progress,
    );
    return (task: task, stages: stages[item.folder] ??= GlobalKey());
  }

  /// The block [item], in progress, wears the colour of.
  CompactBlockKind blockOf(TrackerItem item) => item.isRelease
      ? CompactBlockKind.trackerReleases
      : item.isRoutine
      ? routineBlockOf(item.routineKind)
      : CompactBlockKind.trackerWorking;

  /// What stands before the state of [item]: what is wrong with its folder,
  /// and how much waits for the owner's decision.
  List<Widget> beside(TrackerItem item) {
    final decide = trackerToDecide(
      item,
      list.workflow,
      heardLive: trackerHeardLive(item, book.sessions),
    );
    return [
      for (final (wrong, says) in [
        (item.duplicate, words.trackerTwoFolders),
        (item.headerBroken, words.trackerHeaderBroken),
      ])
        if (wrong)
          Text(
            says,
            style: trackerPlateType(
              theme,
              12,
            ).copyWith(color: theme.colorScheme.error),
          ),
      if (decide > 0)
        TrackerOffersPill(
          key: ValueKey('tracker-working-decide-${item.number}'),
          count: decide,
        ),
    ];
  }

  static Widget? _rowOf(List<Widget> beside) => beside.isEmpty
      ? null
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, each) in beside.indexed) ...[
              if (index > 0) const SizedBox(width: 6),
              each,
            ],
          ],
        );

  /// [all] as the view lays them: one under another, [apart], or in the line
  /// one after another, as many to a row as it holds. One [Wrap] in every
  /// view, so that a plate of the view before stands among those turned
  /// ([TrackerPlateTurns]).
  List<Widget> laid(
    List<TrackerPlate> all, {
    double apart = HeldMeasures.gap,
  }) => all.isEmpty
      ? const []
      : [
          Wrap(
            spacing: HeldMeasures.gap,
            runSpacing: view == HeldView.line ? HeldMeasures.gap : apart,
            children: [
              for (final (:item, :plate) in all)
                TrackerPlateTurn(
                  key: ValueKey(item),
                  turns: turns,
                  order: turns.next(),
                  view: view,
                  child: view == HeldView.line
                      ? plate
                      : SizedBox(width: double.infinity, child: plate),
                ),
            ],
          ),
        ];

  /// A task on its plate, in its [epic]'s section or in none; one not begun
  /// ([brief]) in one line in the full view too. In the line its number and
  /// its stage now alone, and nothing of what stands beside its state.
  TrackerPlate plate(
    TrackerItem item, {
    required CompactBlockKind block,
    SectionPaint? epic,
    bool brief = false,
  }) {
    final keyed = held(item, block: block);
    return (
      item: keyed.stages,
      plate: view == HeldView.line
          ? HeldLinePlate(keyed, on: epic)
          : HeldTaskPlate(
              keyed,
              view: brief ? HeldView.compact : view,
              epic: epic,
              step: brief ? null : steps[item.number],
              beside: _rowOf(beside(item)),
            ),
    );
  }

  /// A task done, on a plate of the Archive's colour: «Выполненные
  /// показывать тоже плашкой с этапами. цвет брать блока "Архив"» (the
  /// owner, 2026-12-26). [at], when it closed, before its state. In the line
  /// as any other there, an epic closed too: «плашки выполненных сделай такими
  /// же как остальные» (the owner, 2026-12-29, task 608).
  TrackerPlate donePlate(TrackerDone done, {SectionPaint? epic, String? at}) {
    final keyed = held(
      done.item,
      block: CompactBlockKind.trackerArchive,
      row: done.row,
    );
    if (view == HeldView.line) {
      return (item: keyed.stages, plate: HeldLinePlate(keyed, on: epic));
    }
    final colour = blockPaint(
      context,
      CompactBlockKind.trackerArchive,
    ).colour(theme.brightness);
    return (
      item: keyed.stages,
      plate: HeldTaskPlate(
        keyed,
        view: view,
        epic: epic,
        beside: at == null
            ? null
            : closedAt(done, at, trackerQuiet(theme, colour)),
      ),
    );
  }

  /// When [done] closed, [at] in words, in [colour].
  Widget closedAt(TrackerDone done, String at, Color colour) => Text(
    at,
    key: ValueKey('tracker-working-closed-${done.item.number}'),
    maxLines: 1,
    softWrap: false,
    style: trackerPlateType(theme, 12).copyWith(color: colour),
  );

  /// A row that folds what stands under it; its words are not chosen.
  Widget fold(
    String says,
    Color colour, {
    required Key key,
    required bool folded,
    required Act act,
    required VoidCallback onPressed,
  }) => PlainPress(
    key: key,
    act: act,
    onPressed: onPressed,
    child: Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          BlockFoldMark(folded: folded, color: colour),
          const SizedBox(width: 4),
          Expanded(
            child: SelectionContainer.disabled(
              child: Text(
                says,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: trackerPlateType(theme, 12).copyWith(color: colour),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  /// Why the archive could not be read whole, under what was; none when it
  /// was. [named], with the project's name, where several stand together.
  Widget? archiveProblem({bool named = false}) =>
      switch (book.archiveProblem(project)) {
        final problem? => Text(
          [
            if (named) pathBaseName(project),
            words.trackerArchiveProblem(trackerRefusalReason(words, problem)),
          ].join(': '),
          key: ValueKey('tracker-working-archive-problem:$project'),
          style: trackerPlateType(
            theme,
            12,
          ).copyWith(color: theme.colorScheme.error),
        ),
        null => null,
      };

  /// The tasks of [epic] by group, as [entries] lay them, on the ground of
  /// its section in [paint]: those at work, those not begun and those done,
  /// each under the row that folds it. One dropped is in the Archive alone.
  List<Widget> epicTasks(
    TrackerItem epic,
    List<TrackerRowEntry> entries,
    SectionPaint paint,
  ) {
    final working = <TrackerPlate>[];
    final pending = <TrackerPlate>[];
    final done = <TrackerDone>[];
    for (final entry in entries) {
      switch (entry) {
        case TrackerEpicTaskEntry(:final item, :final under):
          switch (under) {
            case TrackerEpicGroup.closed:
              if (item.status == TrackerStatus.done) {
                done.add(TrackerDone.live(item));
              }
            case TrackerEpicGroup.pending:
              pending.add(
                plate(
                  item,
                  // The block it would stand in alone: «"В ожидании" тоже
                  // хотелось бы другим цветом. поставь пока из
                  // соответствующих блоков» (the owner, 2026-12-26).
                  block: item.status == TrackerStatus.deferred
                      ? CompactBlockKind.trackerDeferred
                      : CompactBlockKind.trackerBacklog,
                  epic: paint,
                  brief: true,
                ),
              );
            case TrackerEpicGroup.working || null:
              working.add(
                plate(
                  item,
                  block: CompactBlockKind.trackerWorking,
                  epic: paint,
                ),
              );
          }
        case TrackerArchivedTaskEntry(:final row):
          if (row.status == TrackerStatus.done) {
            done.add(TrackerDone.archived(row));
          }
        case _:
      }
    }
    done.sort(TrackerDone.earliestFirst);
    final quiet = trackerQuiet(theme, heldSectionColours(theme, paint).colour);
    final n = epic.number;
    List<Widget> group(
      TrackerEpicGroup group,
      String says,
      List<TrackerPlate> all,
    ) {
      if (all.isEmpty) return const [];
      final folded = folds.isFolded(group, n);
      return [
        fold(
          says,
          quiet,
          key: ValueKey('tracker-working-fold-${group.name}-$n'),
          folded: folded,
          act: Act(OwnerAction.blockFold, what: group, item: n, on: !folded),
          onPressed: () => folds.onFold(group, n, folded: !folded),
        ),
        if (!folded) ...laid(all),
      ];
    }

    return [
      ...group(
        TrackerEpicGroup.working,
        words.trackerWorkingFold(working.length),
        working,
      ),
      ...group(
        TrackerEpicGroup.pending,
        words.trackerPendingFold(pending.length),
        pending,
      ),
      ...group(TrackerEpicGroup.closed, words.trackerClosedFold(done.length), [
        for (final each in done) donePlate(each, epic: paint),
      ]),
    ];
  }
}

/// The tabs under the heading of an epic's page (task 539): «сделать две
/// подвкладки под шапкой эпика: одна - выполняемые задачи, вторая -
/// беседа» (the owner, 2026-12-26).
enum TrackerEpicTab { tasks, talk }

/// The row of the tabs of the page of epic [number], [shown] the one shown,
/// in the colours of its band; on [TrackerEpicTab.tasks] the button of the
/// views at its end. [waits] is a dot on the conversation: the epic waits
/// for the owner, and how is said there.
class TrackerEpicTabs extends StatelessWidget {
  const TrackerEpicTabs({
    super.key,
    required this.number,
    required this.paint,
    required this.shown,
    required this.waits,
    required this.view,
    required this.onTab,
    required this.onView,
  });

  final int number;
  final SectionPaint paint;
  final TrackerEpicTab shown;
  final bool waits;
  final HeldView view;
  final ValueChanged<TrackerEpicTab> onTab;
  final ValueChanged<HeldView> onView;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final colours = heldSectionColours(Theme.of(context), paint);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: _tab(
                    context,
                    TrackerEpicTab.tasks,
                    words.trackerEpicTabTasks,
                  ),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: _tab(
                    context,
                    TrackerEpicTab.talk,
                    words.trackerEpicTabTalk,
                    waits: waits ? words.trackerEpicTabWaits : null,
                  ),
                ),
              ],
            ),
          ),
          if (shown == TrackerEpicTab.tasks)
            HeldViewTabs(
              key: const ValueKey('tracker-epic-view'),
              view: view,
              band: (
                words: colours.words,
                quiet: trackerQuiet(Theme.of(context), colours.colour),
              ),
              onView: onView,
            ),
        ],
      ),
    );
  }

  Widget _tab(
    BuildContext context,
    TrackerEpicTab tab,
    String says, {
    String? waits,
  }) {
    final theme = Theme.of(context);
    final colours = heldSectionColours(theme, paint);
    final on = tab == shown;
    final act = Act(
      OwnerAction.epicTab,
      what: switch (tab) {
        TrackerEpicTab.tasks => ActOf.tasks,
        TrackerEpicTab.talk => ActOf.conversation,
      },
      item: number,
    );
    return Semantics(
      button: true,
      selected: on,
      label: waits == null ? says : '$says, $waits',
      onTap: acted(act, () => onTab(tab)),
      excludeSemantics: true,
      child: PlainPress(
        key: ValueKey('tracker-epic-tab-${tab.name}'),
        act: act,
        onPressed: () => onTab(tab),
        child: HoverGround(
          child: Container(
            height: WindowMeasure.of(context)(26),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: on ? colours.words : Colors.transparent,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    says,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: trackerPlateType(theme, 13).copyWith(
                      color: on
                          ? colours.words
                          : trackerQuiet(theme, colours.colour),
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (waits != null) ...[
                  const SizedBox(width: 6),
                  Tooltip(
                    message: waits,
                    child: Container(
                      key: const ValueKey('tracker-epic-tab-waits'),
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: markCalling(theme.brightness),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the plates of a tab are built from, compared by `==`; none other than
/// the theme, the words and the settings, which are read from the context.
/// What a plate reads besides goes in here, or the tab does not notice it
/// change. The lists and the archives of the book are never changed, a new one
/// comes in their place. [view] is the one in force on the tab, the
/// setting's where [page] has none.
Object trackerPlatesShown(
  BuildContext context,
  TrackerBook book,
  String project,
  ProjectPageLayout page,
  HeldView view,
  Map<int, String> steps,
) =>
    (page: page, plates: trackerListShown(context, book, project, view, steps));

/// What the plates of the tracker of [project] are built from in [view], but
/// for the groups folded: see [trackerPlatesShown].
Object trackerListShown(
  BuildContext context,
  TrackerBook book,
  String project,
  HeldView view,
  Map<int, String> steps,
) {
  final list = book.list(project);
  final now = clock.now().toLocal();
  final values = WindowValues.of(context);
  return (
    book: book,
    project: project,
    list: list,
    archive: book.archive(project),
    archiveProblem: book.archiveProblem(project),
    view: view,
    // The steps, of the full view alone: the others show none.
    steps: Same(view == HeldView.full ? steps : const <int, String>{}),
    // Whether the session that heard of each item lives, as the list has
    // them.
    heard: Same([
      for (final item in list?.items ?? const <TrackerItem>[])
        trackerHeardLive(item, book.sessions),
    ]),
    // What the runs of the routines do: no list has it, the helper's summary
    // does, the sessions and the clock (task 613).
    runs: Same([
      for (final item in list?.routines ?? const <TrackerItem>[])
        if (book.routineLive(project, item.routineKey!) case final live?)
          (item.routineKey, routineStateOf(book, live, now, values)),
    ]),
    // The days on the plates are told from today.
    day: DateTime(now.year, now.month, now.day),
  );
}

/// Keeps what a tab of plates built while what it shows is the same. The
/// centre listens to the sessions and the book and hands the tab over at each
/// word of theirs, several times a second while sessions work, and an epic
/// keeps hundreds of plates (2026-12-29).
///
/// What is built outlives the widget it was built for: its presses go through
/// [State.widget].
mixin TrackerPlatesKept<W extends StatefulWidget> on State<W> {
  Object? _shown;
  Widget? _built;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _built = null;
  }

  /// What [build] built for the same [shown], or what it builds now.
  Widget kept(Object shown, Widget Function() build) {
    final built = _built;
    if (built != null && shown == _shown) return built;
    _shown = shown;
    return _built = build();
  }
}

/// The tab «Tasks» of the page of [epic] (task 539): its tasks as its
/// section on the tab «In progress» of its project's page has them, over the
/// whole room under the page's heading, on the ground of that section.
class TrackerEpicTasks extends StatefulWidget {
  const TrackerEpicTasks({
    super.key,
    required this.book,
    required this.project,
    required this.epic,
    required this.paint,
    this.archived,
    required this.page,
    required this.onPage,
    required this.onOpen,
    required this.onAddress,
    this.steps = const {},
  });

  final TrackerBook book;

  /// The project's folder, absolute.
  final String project;
  final TrackerItem epic;

  /// The colours of the page's heading, those of the epic's block.
  final SectionPaint paint;

  /// The tasks of an epic of the archive, which its snapshot has; none for a
  /// live epic, whose tasks the list and the archive have.
  final List<TrackerArchiveRow>? archived;

  /// See [TrackerPlates].
  final ProjectPageLayout page;
  final void Function(ProjectPageLayout Function(ProjectPageLayout page))
  onPage;
  final ValueChanged<int> onOpen;
  final ValueChanged<Uri> onAddress;
  final Map<int, String> steps;

  @override
  State<TrackerEpicTasks> createState() => _TrackerEpicTasksState();
}

class _TrackerEpicTasksState extends State<TrackerEpicTasks>
    with TrackerPlatesKept {
  final _stages = <String, GlobalKey>{};
  final _turns = TrackerPlateTurns();

  HeldView get _view =>
      widget.page.epicViewIn(WindowValues.of(context), widget.epic.number);

  @override
  Widget build(BuildContext context) => kept((
    plates: trackerPlatesShown(
      context,
      widget.book,
      widget.project,
      widget.page,
      _view,
      widget.steps,
    ),
    epic: widget.epic,
    paint: widget.paint,
    archived: widget.archived,
    reading: widget.book.archiveReading(widget.project),
  ), () => _build(context));

  Widget _build(BuildContext context) {
    final book = widget.book;
    final list = book.list(widget.project);
    if (list == null) return const SizedBox.shrink();
    final plates = TrackerPlates(
      context,
      book: book,
      project: widget.project,
      list: list,
      view: _view,
      folds: trackerPageFolds(widget.page, (change) => widget.onPage(change)),
      onOpen: (item) => widget.onOpen(item.number),
      onAddress: (address) => widget.onAddress(address),
      steps: widget.steps,
      stages: _stages,
      turns: _turns..begin(),
    );
    final epic = widget.epic;
    final snapshot = widget.archived;
    final paint = widget.paint;
    final tasks = plates.epicTasks(
      epic,
      snapshot == null
          ? trackerEpicEntries(
              list,
              epic,
              archive: book.archive(widget.project)?.rows ?? const [],
            )
          : trackerEpicSnapshotEntries(snapshot),
      paint,
    );
    plates.settle();
    // The tasks of a live epic that closed are in the archive, read after
    // the list: while it is not read, or could not be, that there are none
    // is not known.
    final problem = snapshot == null ? plates.archiveProblem() : null;
    final none =
        tasks.isEmpty &&
        problem == null &&
        (snapshot != null || !book.archiveReading(widget.project));
    final rows = [
      ...tasks,
      ?problem,
      if (none)
        Text(
          plates.words.trackerEpicNoTasks,
          key: const ValueKey('tracker-epic-none'),
          style: trackerPlateType(
            plates.theme,
            HeldMeasures.titleSize,
          ).copyWith(color: plates.theme.colorScheme.onSurfaceVariant),
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      // Where it was left, while the window is open.
      key: PageStorageKey('tracker-epic:${widget.project}#${epic.number}'),
      padding: HeldMeasures.inset,
      // On a layer of its own, as the plates of [TrackerWorkingView] are.
      child: RepaintBoundary(
        child: DecoratedBox(
          key: const ValueKey('tracker-epic-tasks'),
          decoration: BoxDecoration(
            color: heldSectionColours(plates.theme, paint).ground,
            borderRadius: BorderRadius.circular(heldSectionRadius),
          ),
          child: Padding(
            padding: const EdgeInsets.all(HeldMeasures.gap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, row) in rows.indexed) ...[
                  if (index > 0) const SizedBox(height: HeldMeasures.gap),
                  row,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
