import 'package:material_ui/material_ui.dart';

import '../console/held_plates.dart' show HeldMeasures;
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
/// ([steps]). Built again as the sessions and the book tell, by the centre,
/// which listens to both.
class TrackerWorkingView extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final kept = WindowValues.of(context).time(WindowNumber.closedShown);
    final list = book.list(project);
    if (list == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final archive = book.archive(project)?.rows ?? const <TrackerArchiveRow>[];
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
      child: TrackerBoard(
        book: book,
        parts: [
          (
            project: project,
            list: list,
            places: places,
            done: (now) => trackerDoneLately(list, archive, now, kept: kept),
            folds: trackerPageFolds(page, onPage),
            steps: steps,
            onOpen: (item) => onOpen(item.number),
          ),
        ],
        view: page.view,
        doneKept: kept,
        doneFolded: page.doneFolded,
        onDoneFold: (folded) =>
            onPage((page) => page.copyWith(doneFolded: folded)),
        onAddress: onAddress,
        none: Text(
          AppLocalizations.of(context)!.projectPageNothingWorking,
          key: const ValueKey('tracker-working-none'),
          style: trackerPlateType(
            theme,
            HeldMeasures.titleSize,
          ).copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
