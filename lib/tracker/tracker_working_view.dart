import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart' show formatTimeNear;
import '../console/held_header.dart' show HeldHeader;
import '../console/held_plates.dart';
import '../console/held_view.dart';
import '../console/session_words.dart' show HeldKind, HeldStages, HeldTask;
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/blocks/agent_marks.dart' show AgentSign;
import '../panel/blocks/agents_block.dart' show markCalling;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart' show BlockFoldMark;
import '../shared/app_buttons.dart' show PlainPress;
import '../window/project_page_layout.dart';
import 'tracker_book.dart';
import 'tracker_done.dart';
import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerRefusalReason;
import 'tracker_pill.dart';
import 'tracker_row_entries.dart';
import 'tracker_row_parts.dart' show trackerQuiet;
import 'tracker_sessions.dart' show trackerHeardLive;
import 'tracker_stage_actions.dart' show trackerToDecide;
import 'tracker_stage_pills.dart';
import 'tracker_task_view.dart' show TrackerHeld, trackerItemHeld;

/// The tab «In progress» of a project's page (task 532): what the panel's
/// block In progress holds ([trackerWorkingPlaces]), over the whole centre,
/// on the plates an epic's tab stands its tasks on. «сейчас там очень неудобно
/// смотреть за задачами» (the owner, 2026-12-26).
///
/// The epics and the tasks of none stand by number, and so do an epic's
/// tasks in a group: «остальные - по порядку как добавлены». Under an epic
/// those not begun wear the colour of the block they would stand in alone,
/// the Backlog's or the Deferred's, and those done the Archive's; at the
/// foot stands what closed within a day ([trackerDoneLately]). One button,
/// in the bar of tabs, turns the view of them all ([ProjectPageLayout.view]).
///
/// Under a task or an epic, in the full view, what its session does now
/// ([steps]). Built again as the sessions and the book tell, by the centre,
/// which listens to both.
class TrackerWorkingView extends StatefulWidget {
  const TrackerWorkingView({
    super.key,
    required this.book,
    required this.project,
    required this.page,
    required this.onPage,
    required this.onOpen,
    required this.steps,
  });

  final TrackerBook book;

  /// The project's folder, absolute.
  final String project;

  /// How the owner left the tab: its view and what is folded.
  final ProjectPageLayout page;
  final void Function(ProjectPageLayout Function(ProjectPageLayout page))
  onPage;

  /// Shows the item of the number, as a press on its row of the block does.
  final ValueChanged<int> onOpen;

  /// What the session of an item does now, by the item's number
  /// (`trackerSteps`).
  final Map<int, String> steps;

  @override
  State<TrackerWorkingView> createState() => _TrackerWorkingViewState();
}

class _TrackerWorkingViewState extends State<TrackerWorkingView> {
  /// The key each item's stages are read under, by its folder: kept while
  /// it stands here, so that a turn of the view does not read it again.
  final _stages = <String, GlobalKey>{};

  /// When what is done reads otherwise ([trackerDoneTurns]).
  DateTime? _turnsAt;
  Timer? _turn;

  @override
  void dispose() {
    _turn?.cancel();
    super.dispose();
  }

  void _turnAt(DateTime? at, DateTime now) {
    if (at == _turnsAt && (_turn?.isActive ?? at == null)) return;
    _turnsAt = at;
    _turn?.cancel();
    _turn = at == null
        ? null
        : Timer(at.difference(now), () {
            if (mounted) setState(() {});
          });
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.book.list(widget.project);
    if (list == null) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final now = clock.now();
    final archive =
        widget.book.archive(widget.project)?.rows ??
        const <TrackerArchiveRow>[];
    final places = trackerWorkingPlaces(
      list,
      waitingOnly: false,
      heardLive: _heardLive,
      archive: archive,
      folds: const TrackerEpicFolds.none(),
    )..sort(_byNumber);
    final done = trackerDoneLately(list, archive, now);
    _turnAt(trackerDoneTurns(done, now), now);
    final drawn = <String>{};
    final rows = [
      if (places.isEmpty)
        Text(
          words.projectPageNothingWorking,
          key: const ValueKey('tracker-working-none'),
          style: trackerPlateType(
            theme,
            HeldHeader.titleSize,
          ).copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ..._places(context, words, list, places, drawn),
      ..._doneLately(context, words, list, done, now, drawn),
    ];
    _stages.removeWhere((folder, _) => !drawn.contains(folder));
    return SingleChildScrollView(
      // Where it was left, while the window is open.
      key: PageStorageKey('tracker-working:${widget.project}'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
      child: _spaced(rows),
    );
  }

  static int _byNumber(TrackerWorkingPlace a, TrackerWorkingPlace b) {
    final byNumber = a.item.number.compareTo(b.item.number);
    return byNumber != 0 ? byNumber : a.item.folder.compareTo(b.item.folder);
  }

  bool _heardLive(TrackerItem item) =>
      trackerHeardLive(item, widget.book.sessions);

  /// [rows] one under another, a little wider apart than an epic's tasks,
  /// and wider yet round an epic.
  Widget _spaced(List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, row) in rows.indexed) ...[
        if (index > 0)
          SizedBox(
            height: row is HeldSection || rows[index - 1] is HeldSection
                ? 8
                : 6,
          ),
        row,
      ],
    ],
  );

  Widget _chips(List<Widget> chips) => Wrap(
    spacing: HeldHeader.gap,
    runSpacing: HeldHeader.gap,
    children: chips,
  );

  /// The epics' sections and the tasks of none, in the line's view the tasks
  /// between two sections wrapping together.
  List<Widget> _places(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    List<TrackerWorkingPlace> places,
    Set<String> drawn,
  ) {
    final line = widget.page.view == HeldView.line;
    final rows = <Widget>[];
    var chips = <Widget>[];
    void flush() {
      if (chips.isEmpty) return;
      rows.add(_chips(chips));
      chips = [];
    }

    for (final place in places) {
      if (place.item.isEpic || place.item.isRelease) {
        flush();
        rows.add(_section(context, words, list, place, drawn));
      } else {
        final plate = _plate(
          context,
          words,
          list,
          place.item,
          drawn,
          block: CompactBlockKind.trackerWorking,
        );
        (line ? chips : rows).add(plate);
      }
    }
    flush();
    return rows;
  }

  /// [item] of [list] as a plate draws it, or [row] of the archive, on a
  /// plate of the colour of [block]. One the owner may go on with says so in
  /// place of «open», as its row of the block does ([trackerMayGoOn]).
  HeldKeyed _held(
    BuildContext context,
    AppLocalizations words,
    TrackerItem item,
    Set<String> drawn, {
    required CompactBlockKind block,
    TrackerArchiveRow? row,
  }) {
    drawn.add(item.folder);
    final TrackerHeld held = trackerItemHeld(
      words,
      widget.book,
      widget.project,
      item,
      row: row,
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
      title: held.title,
      label: held.label,
      state: goesOn ? words.trackerMayGoOnPill.toLowerCase() : held.state,
      pill: goesOn ? (_) => mayGoOn() : held.pill,
      lineState: goesOn ? (_) => mayGoOn(flush: true) : held.lineState,
      calling: held.calling,
      plainWork: !goesOn && held.plainWork,
      block: block,
      open: () => widget.onOpen(item.number),
      turnType: null,
      // In the line a stage would stand in place of the state.
      stages: goesOn && widget.page.view == HeldView.line ? null : held.stages,
      progress: held.progress,
      epic: null,
      within: null,
    );
    return (task: task, stages: _stages[item.folder] ??= GlobalKey());
  }

  /// What stands before the state of [item]: what is wrong with its folder,
  /// and how much waits for the owner's decision.
  List<Widget> _beside(
    ThemeData theme,
    AppLocalizations words,
    TrackerList list,
    TrackerItem item,
  ) {
    final decide = trackerToDecide(
      item,
      list.workflow,
      heardLive: _heardLive(item),
    );
    return [
      for (final (wrong, says) in [
        (item.duplicate, words.todoTrackerTwoFolders),
        (item.headerBroken, words.todoTrackerHeaderBroken),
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

  /// A task on its plate, in its [epic]'s section or in none; one not begun
  /// ([brief]) in one line in the full view too.
  Widget _plate(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem item,
    Set<String> drawn, {
    required CompactBlockKind block,
    SectionPaint? epic,
    bool brief = false,
  }) {
    final keyed = _held(context, words, item, drawn, block: block);
    final beside = _rowOf(_beside(Theme.of(context), words, list, item));
    if (widget.page.view == HeldView.line) {
      final plate = HeldLinePlate(keyed, on: epic);
      if (beside == null) return plate;
      return heldOpening(
        keyed.task.open,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: plate),
            const SizedBox(width: 4),
            beside,
          ],
        ),
      );
    }
    return HeldTaskPlate(
      keyed,
      view: brief ? HeldView.compact : widget.page.view,
      epic: epic,
      step: brief ? null : widget.steps[item.number],
      beside: beside,
      opensWhole: true,
    );
  }

  /// A task done, on a plate of the Archive's colour: «Выполненные
  /// показывать тоже плашкой с этапами. цвет брать блока "Архив"» (the
  /// owner, 2026-12-26). [at], when it closed, before its state.
  Widget _donePlate(
    BuildContext context,
    AppLocalizations words,
    TrackerDone done,
    Set<String> drawn, {
    SectionPaint? epic,
    String? at,
  }) {
    final keyed = _held(
      context,
      words,
      done.item,
      drawn,
      block: CompactBlockKind.trackerArchive,
      row: done.row,
    );
    if (widget.page.view == HeldView.line) {
      return HeldLinePlate(keyed, on: epic);
    }
    final theme = Theme.of(context);
    final colour = blockPaint(
      context,
      CompactBlockKind.trackerArchive,
    ).colour(theme.brightness);
    return HeldTaskPlate(
      keyed,
      view: widget.page.view,
      epic: epic,
      beside: at == null
          ? null
          : _closedAt(theme, done, at, trackerQuiet(theme, colour)),
      opensWhole: true,
    );
  }

  Widget _closedAt(
    ThemeData theme,
    TrackerDone done,
    String at,
    Color colour,
  ) => Text(
    at,
    key: ValueKey('tracker-working-closed-${done.item.number}'),
    maxLines: 1,
    softWrap: false,
    style: trackerPlateType(theme, 12).copyWith(color: colour),
  );

  /// The band of an epic's or a release's section: its number and title,
  /// its stage now where the section does not stand them all, [beside], its
  /// state, an epic's progress.
  Widget _band(
    ThemeData theme,
    HeldKeyed keyed,
    SectionPaint paint, {
    required bool stageNow,
    required List<Widget> beside,
  }) {
    final task = keyed.task;
    final n = task.number;
    final colours = heldSectionColours(theme, paint);
    final stages = task.stages;
    return Row(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Flexible(
                  child: heldNumbered(
                    task,
                    style: trackerPlateType(theme, HeldHeader.bandTitleSize),
                    words: colours.words,
                    text: colours.words,
                    wraps: false,
                    tipped: true,
                    sign: switch (task.kind) {
                      HeldKind.epic => AgentSign.peak,
                      HeldKind.release => AgentSign.tag,
                      HeldKind.task => null,
                    },
                  ),
                ),
                if (stageNow && stages != null) ...[
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * HeldHeader.stateShare,
                    ),
                    child: heldReadStages(
                      stages,
                      keyed.stages,
                      (_) => TrackerStageNow(
                        key: ValueKey('held-$n-now'),
                        cycle: stages.cycle,
                        item: stages.item,
                        paint: paint,
                        plate: colours.band,
                        calling: task.calling,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        for (final each in beside) ...[const SizedBox(width: 8), each],
        const SizedBox(width: 8),
        Semantics(
          key: ValueKey('held-$n-state'),
          label: task.state,
          excludeSemantics: true,
          child: task.pill(colours.colour),
        ),
        if (task.progress case final progress?) ...[
          const SizedBox(width: 8),
          ...heldProgress(
            theme,
            n,
            progress,
            ground: colours.ground,
            words: colours.words,
          ),
        ],
      ],
    );
  }

  /// The stages of an epic or a release under its band, in the full view.
  Widget _sectionStages(
    HeldKeyed keyed,
    HeldStages stages,
    SectionPaint paint,
    Color ground,
  ) {
    final n = keyed.task.number;
    return heldReadStages(
      stages,
      keyed.stages,
      (reasons) => TrackerStagePills(
        key: ValueKey('held-$n-stages'),
        cycle: stages.cycle,
        item: stages.item,
        paint: paint,
        plate: ground,
        keyPrefix: 'held-$n-stage',
        reasons: reasons,
        calling: keyed.task.calling,
      ),
    );
  }

  /// An epic with its tasks by group, or a release at a gate.
  Widget _section(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerWorkingPlace place,
    Set<String> drawn,
  ) {
    final theme = Theme.of(context);
    final item = place.item;
    final view = widget.page.view;
    final block = item.isRelease
        ? CompactBlockKind.trackerReleases
        : CompactBlockKind.trackerWorking;
    final keyed = _held(context, words, item, drawn, block: block);
    final paint = blockPaint(context, block);
    final colours = heldSectionColours(theme, paint);
    final begun = <Widget>[];
    final pending = <Widget>[];
    final done = <TrackerDone>[];
    for (final entry in place.entries) {
      switch (entry) {
        case TrackerEpicTaskEntry(:final item, :final under):
          switch (under) {
            case TrackerEpicGroup.closed:
              if (item.status == TrackerStatus.done) {
                done.add(TrackerDone.live(item));
              }
            case TrackerEpicGroup.pending:
              pending.add(
                _plate(
                  context,
                  words,
                  list,
                  item,
                  drawn,
                  // The block it would stand in alone: «"В ожидании" тоже
                  // хотелось бы другим цветом. поставь пока из
                  // соответствующих блоков» (the owner, 2026-12-26).
                  block: item.status == TrackerStatus.deferred
                      ? CompactBlockKind.trackerDeferred
                      : CompactBlockKind.todo,
                  epic: paint,
                  brief: true,
                ),
              );
            case TrackerEpicGroup.working || null:
              begun.add(
                _plate(
                  context,
                  words,
                  list,
                  item,
                  drawn,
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
    done.sort(TrackerDone.latestFirst);
    final quiet = trackerQuiet(theme, colours.colour);
    final n = item.number;
    List<Widget> group(TrackerEpicGroup group, String says, List<Widget> all) {
      if (all.isEmpty) return const [];
      final folded = widget.page.isFolded(group, n);
      return [
        _fold(
          theme,
          says,
          quiet,
          key: ValueKey('tracker-working-fold-${group.name}-$n'),
          folded: folded,
          act: Act(OwnerAction.blockFold, what: group, item: n, on: !folded),
          onPressed: () => widget.onPage(
            (page) => page.withFolded(group, n, folded: !folded),
          ),
        ),
        if (!folded) ..._rows(all),
      ];
    }

    return HeldSection(
      sectionKey: ValueKey('held-$n-section'),
      bandKey: ValueKey('held-$n-band'),
      paint: paint,
      // An epic by its heading, over its tasks; a release, a plate with its
      // stages alone, by all of it.
      onBand: item.isRelease ? null : keyed.task.open,
      onPressed: item.isRelease ? keyed.task.open : null,
      band: _band(
        theme,
        keyed,
        paint,
        stageNow: view != HeldView.full,
        beside: _beside(theme, words, list, item),
      ),
      body: [
        if (view == HeldView.full) ...[
          if (keyed.task.stages case final stages?)
            _sectionStages(keyed, stages, paint, colours.ground),
          if (widget.steps[n] case final step? when item.isEpic)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: heldStep(theme, n, step, colours.colour),
            ),
        ],
        if (begun.isNotEmpty) ..._rows(begun),
        ...group(
          TrackerEpicGroup.pending,
          words.trackerPendingFold(pending.length),
          pending,
        ),
        ...group(
          TrackerEpicGroup.closed,
          words.trackerClosedFold(done.length),
          [
            for (final each in done)
              _donePlate(context, words, each, drawn, epic: paint),
          ],
        ),
      ],
    );
  }

  /// [plates] one under another, or wrapping in the line's view.
  List<Widget> _rows(List<Widget> plates) =>
      widget.page.view == HeldView.line ? [_chips(plates)] : plates;

  /// A row that folds what stands under it.
  Widget _fold(
    ThemeData theme,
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
            child: Text(
              says,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: trackerPlateType(theme, 12).copyWith(color: colour),
            ),
          ),
        ],
      ),
    ),
  );

  /// «Done» at the foot: what closed within a day, and why the archive
  /// could not be read whole, when it could not.
  List<Widget> _doneLately(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    List<TrackerDone> done,
    DateTime now,
    Set<String> drawn,
  ) {
    final theme = Theme.of(context);
    final problem = widget.book.archiveProblem(widget.project);
    if (done.isEmpty && problem == null) return const [];
    final folded = widget.page.doneFolded;
    return [
      if (done.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: _fold(
            theme,
            words.projectPageDone(done.length),
            theme.colorScheme.onSurfaceVariant,
            key: const ValueKey('tracker-working-fold-done'),
            folded: folded,
            act: Act(
              OwnerAction.blockFold,
              what: TrackerEpicGroup.closed,
              on: !folded,
            ),
            onPressed: () => widget.onPage(
              (page) => page.copyWith(doneFolded: !page.doneFolded),
            ),
          ),
        ),
      if (problem != null)
        Text(
          words.trackerArchiveProblem(trackerRefusalReason(words, problem)),
          key: const ValueKey('tracker-working-archive-problem'),
          style: trackerPlateType(
            theme,
            12,
          ).copyWith(color: theme.colorScheme.error),
        ),
      if (done.isNotEmpty && !folded)
        ..._rows([
          for (final each in done)
            if (each.item.isEpic && widget.page.view != HeldView.line)
              _doneEpic(context, words, each, now, drawn)
            else
              _donePlate(
                context,
                words,
                each,
                drawn,
                at: _when(words, each, now),
              ),
        ]),
    ];
  }

  static String? _when(
    AppLocalizations words,
    TrackerDone done,
    DateTime now,
  ) => switch (done.closed) {
    final closed? => formatTimeNear(words, closed, now: now),
    null => null,
  };

  /// An epic closed: its section with no task, which are in its tab.
  Widget _doneEpic(
    BuildContext context,
    AppLocalizations words,
    TrackerDone done,
    DateTime now,
    Set<String> drawn,
  ) {
    const block = CompactBlockKind.trackerArchive;
    final theme = Theme.of(context);
    final keyed = _held(
      context,
      words,
      done.item,
      drawn,
      block: block,
      row: done.row,
    );
    final paint = blockPaint(context, block);
    final colours = heldSectionColours(theme, paint);
    final n = done.item.number;
    return HeldSection(
      sectionKey: ValueKey('held-$n-section'),
      bandKey: ValueKey('held-$n-band'),
      paint: paint,
      onPressed: keyed.task.open,
      band: _band(
        theme,
        keyed,
        paint,
        stageNow: false,
        beside: [
          if (_when(words, done, now) case final at?)
            _closedAt(theme, done, at, colours.words),
        ],
      ),
      body: [
        if (widget.page.view == HeldView.full)
          if (keyed.task.stages case final stages?)
            _sectionStages(keyed, stages, paint, colours.ground),
      ],
    );
  }
}
