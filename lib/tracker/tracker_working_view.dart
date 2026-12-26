import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart' show formatTimeNear;
import '../console/held_header.dart' show HeldHeader;
import '../console/held_plates.dart';
import '../console/held_view.dart';
import '../console/session_words.dart' show HeldKind, HeldStages;
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/blocks/agent_marks.dart' show AgentSign;
import '../panel/blocks/section_colours.dart';
import '../window/project_page_layout.dart';
import 'tracker_book.dart';
import 'tracker_done.dart';
import 'tracker_epic_tasks.dart';
import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_row_entries.dart';
import 'tracker_sessions.dart' show trackerHeardLive;
import 'tracker_stage_pills.dart';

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
    final plates = TrackerPlates(
      context,
      book: widget.book,
      project: widget.project,
      list: list,
      page: widget.page,
      onPage: widget.onPage,
      onOpen: widget.onOpen,
      steps: widget.steps,
      stages: _stages,
    );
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
      ..._places(plates, places),
      ..._doneLately(plates, done, now),
    ];
    plates.settle();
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

  /// The epics' sections and the tasks of none.
  List<Widget> _places(
    TrackerPlates plates,
    List<TrackerWorkingPlace> places,
  ) => [
    for (final place in places)
      place.item.isEpic || place.item.isRelease
          ? _section(plates, place)
          : plates.plate(place.item, block: CompactBlockKind.trackerWorking),
  ];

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
  Widget _section(TrackerPlates plates, TrackerWorkingPlace place) {
    final theme = plates.theme;
    final item = place.item;
    final view = widget.page.view;
    final block = item.isRelease
        ? CompactBlockKind.trackerReleases
        : CompactBlockKind.trackerWorking;
    final keyed = plates.held(item, block: block);
    final paint = blockPaint(context, block);
    final colours = heldSectionColours(theme, paint);
    final n = item.number;
    final tasks = item.isEpic
        ? plates.epicTasks(item, place.entries, paint)
        : const <Widget>[];
    return HeldSection(
      sectionKey: ValueKey('held-$n-section'),
      bandKey: ValueKey('held-$n-band'),
      paint: paint,
      // An epic by its heading, over its tasks; one with none, and a
      // release, a plate with its stages alone, by all of it.
      onBand: tasks.isEmpty ? null : keyed.task.open,
      onPressed: tasks.isEmpty ? keyed.task.open : null,
      band: _band(
        theme,
        keyed,
        paint,
        stageNow: view != HeldView.full,
        beside: plates.beside(item),
      ),
      body: [
        if (view == HeldView.full) ...[
          if (keyed.task.stages case final stages?)
            // The heading's second line, pressed as the first (task 541).
            heldOpening(
              keyed.task.open,
              _sectionStages(keyed, stages, paint, colours.ground),
            ),
          if (widget.steps[n] case final step? when item.isEpic)
            heldOpening(
              keyed.task.open,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: heldStep(theme, n, step, colours.colour),
              ),
            ),
        ],
        ...tasks,
      ],
    );
  }

  /// «Done» at the foot: what closed within a day, and why the archive
  /// could not be read whole, when it could not.
  List<Widget> _doneLately(
    TrackerPlates plates,
    List<TrackerDone> done,
    DateTime now,
  ) {
    final TrackerPlates(:words, :theme) = plates;
    final problem = plates.archiveProblem();
    if (done.isEmpty && problem == null) return const [];
    final folded = widget.page.doneFolded;
    return [
      if (done.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: plates.fold(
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
      ?problem,
      if (done.isNotEmpty && !folded)
        for (final each in done)
          each.item.isEpic
              ? _doneEpic(plates, each, now)
              : plates.donePlate(each, at: _when(words, each, now)),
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
  Widget _doneEpic(TrackerPlates plates, TrackerDone done, DateTime now) {
    const block = CompactBlockKind.trackerArchive;
    final theme = plates.theme;
    final keyed = plates.held(done.item, block: block, row: done.row);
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
          if (_when(plates.words, done, now) case final at?)
            plates.closedAt(done, at, colours.words),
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
