import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../l10n/app_localizations.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_filter.dart';
import '../../tracker/tracker_model.dart';

/// Tells a block of the tracker which task the window just added
/// ([TrackerBook.justAdded]) its filter hides: the block says so under its
/// heading ([TrackerNewHiddenLine], task 82). A block's state keeps one.
class TrackerNewHidden {
  /// The task said last and the filter that hid it when it was first said.
  /// Its project too: the block goes from one to another, and the numbers of
  /// two meet.
  ({String project, int number, TrackerFilter filter})? _said;

  /// The number of the task just added to [list] while [filter] hides it in
  /// [shelf]'s block, the one that holds it ([TrackerPlacing]). A change of
  /// the filter that still hides it takes the line away, and [book] forgets
  /// the task; one that shows it leaves it to the rows, which scroll to it.
  int? of(
    TrackerBook book,
    TrackerList list,
    TrackerShelf shelf,
    TrackerFilter filter,
  ) {
    final project = list.project;
    final number = book.justAdded(project);
    if (number == null) return null;
    final item = list.items.where((item) => item.number == number).firstOrNull;
    if (item == null ||
        !TrackerPlacing.of(list).holds(shelf, item) ||
        filter.shows(item)) {
      return null;
    }
    final said = _said;
    if (said != null &&
        said.project == project &&
        said.number == number &&
        said.filter != filter) {
      // Not in the middle of a build: the book tells its listeners.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => book.dropJustAdded(project, number),
      );
      return null;
    }
    _said = (project: project, number: number, filter: filter);
    return number;
  }
}

/// «#N is hidden by the filter» and «Show» under the heading of [shelf]'s
/// block, which shows every task again ([onShow]): the rows then scroll to
/// the task.
class TrackerNewHiddenLine extends StatelessWidget {
  const TrackerNewHiddenLine({
    super.key,
    required this.shelf,
    required this.number,
    required this.onShow,
  });

  final TrackerShelf shelf;
  final int number;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final text = Theme.of(context).textTheme;
    return Padding(
      key: ValueKey(shelf.keyOf('tracker-new-hidden')),
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(words.trackerNewHidden(number), style: text.bodySmall),
          TextButton(
            key: ValueKey(shelf.keyOf('tracker-new-show')),
            style: TextButton.styleFrom(
              textStyle: text.bodySmall,
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: Size.zero,
            ),
            onPressed: acted(
              const Act(OwnerAction.trackerView, what: ActOf.showNew),
              onShow,
            ),
            child: Text(words.trackerNewShow),
          ),
        ],
      ),
    );
  }
}
