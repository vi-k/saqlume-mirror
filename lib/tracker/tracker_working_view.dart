import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:material_ui/material_ui.dart';

import '../console/held_plates.dart' show HeldMeasures;
import '../console/held_view.dart';
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../window/project_page_layout.dart';
import 'tracker_board.dart';
import 'tracker_book.dart';
import 'tracker_done.dart';
import 'tracker_epic_tasks.dart';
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
/// ([steps]). The centre listens to the sessions and the book and hands the
/// tab over at each word of theirs, several times a second while sessions
/// work; the plates are built again only when what stands on them changed
/// ([_Shown]).
class TrackerWorkingView extends StatefulWidget {
  const TrackerWorkingView({
    super.key,
    required this.book,
    required this.project,
    required this.page,
    required this.onPage,
    required this.onOpen,
    required this.onAddress,
    required this.steps,
  });

  final TrackerBook book;

  /// The project's folder, absolute.
  final String project;

  /// How the owner left the tab: its view and what is folded.
  final ProjectPageLayout page;
  final void Function(ProjectPageLayout Function(ProjectPageLayout page))
  onPage;

  /// Shows the item of the number.
  final ValueChanged<int> onOpen;

  /// See [TrackerBoard.onAddress].
  final ValueChanged<Uri> onAddress;

  /// What the session of an item does now, by the item's number
  /// (`trackerSteps`).
  final Map<int, String> steps;

  @override
  State<TrackerWorkingView> createState() => _TrackerWorkingViewState();
}

/// What the plates of the tab are built from; none other than the theme, the
/// words and the settings, which are read from the context. The lists and the
/// archives of the book are never changed, a new one comes in their place.
typedef _Shown = ({
  TrackerBook book,
  String project,
  TrackerList? list,
  TrackerArchiveRows? archive,
  Object? archiveProblem,
  ProjectPageLayout page,

  /// The steps, of the full view alone: the others show none.
  Map<int, String> steps,

  /// Whether the session that heard of each item lives, as the list has them.
  List<bool> heard,

  /// The day it is: the days on the plates are told from it.
  DateTime day,
});

class _TrackerWorkingViewState extends State<TrackerWorkingView> {
  _Shown? _shown;
  Widget? _built;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _built = null;
  }

  static bool _same(_Shown a, _Shown b) =>
      identical(a.book, b.book) &&
      a.project == b.project &&
      identical(a.list, b.list) &&
      identical(a.archive, b.archive) &&
      a.archiveProblem == b.archiveProblem &&
      a.page == b.page &&
      mapEquals(a.steps, b.steps) &&
      listEquals(a.heard, b.heard) &&
      a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final list = book.list(widget.project);
    final now = clock.now().toLocal();
    final shown = (
      book: book,
      project: widget.project,
      list: list,
      archive: book.archive(widget.project),
      archiveProblem: book.archiveProblem(widget.project),
      page: widget.page,
      steps: widget.page.view == HeldView.full
          ? widget.steps
          : const <int, String>{},
      heard: [
        for (final item in list?.items ?? const <TrackerItem>[])
          trackerHeardLive(item, book.sessions),
      ],
      day: DateTime(now.year, now.month, now.day),
    );
    final built = _built;
    if (built != null && _same(_shown!, shown)) return built;
    _shown = shown;
    return _built = _build(context, shown);
  }

  // The presses go through [widget]: what is built outlives the widget it was
  // built for.
  void _onPage(ProjectPageLayout Function(ProjectPageLayout page) change) =>
      widget.onPage(change);

  Widget _build(BuildContext context, _Shown shown) {
    final (
      :book,
      :project,
      :list,
      :page,
      :steps,
      archive: read,
      heard: _,
      day: _,
      archiveProblem: _,
    ) = shown;
    final kept = WindowValues.of(context).time(WindowNumber.closedShown);
    if (list == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final archive = read?.rows ?? const <TrackerArchiveRow>[];
    final places = trackerWorkingPlaces(
      list,
      waitingOnly: false,
      heardLive: (item) => trackerHeardLive(item, book.sessions),
      archive: archive,
      folds: const TrackerEpicFolds.none(),
    );
    return SingleChildScrollView(
      // Where it was left, while the window is open.
      key: PageStorageKey('tracker-working:$project'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
      // On a layer of its own, which a scroll moves as it is: without one
      // each step of it drew every plate, those off the screen too, and a
      // project's epics keep hundreds of them (2026-12-29).
      child: RepaintBoundary(
        child: TrackerBoard(
          book: book,
          parts: [
            (
              project: project,
              list: list,
              places: places,
              done: (now) => trackerDoneLately(list, archive, now, kept: kept),
              folds: trackerPageFolds(page, _onPage),
              steps: steps,
              onOpen: (item) => widget.onOpen(item.number),
            ),
          ],
          view: page.view,
          doneKept: kept,
          doneFolded: page.doneFolded,
          onDoneFold: (folded) =>
              _onPage((page) => page.copyWith(doneFolded: folded)),
          onAddress: (address) => widget.onAddress(address),
          none: Text(
            AppLocalizations.of(context)!.projectPageNothingWorking,
            key: const ValueKey('tracker-working-none'),
            style: trackerPlateType(
              theme,
              HeldMeasures.titleSize,
            ).copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
