import 'package:material_ui/material_ui.dart';

import '../console/project_history.dart';
import '../l10n/app_localizations.dart';
import '../tracker/todo_file.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_start_offer.dart';
import 'shown_project.dart';
import 'tab_offer.dart';
import 'window_controller.dart';

/// The Tracker tab of a project with no tracker, and its Routines tab, in
/// place of their blocks: that there is none, and the button that starts one
/// ([TrackerStartOffer]). By the owner's words of 2026-12-27, «сделай подпись
/// об отсутствии, добавь кнопку создания трекера» (task 588), and of the
/// Routines, «для неё надо сделать тоже самое» (task 591). Where none may be kept it says why, and
/// with no session's console in the centre it says that alone.
class TrackerTabOffer extends StatelessWidget {
  const TrackerTabOffer({
    super.key,
    required this.shown,
    required this.window,
    required this.tracker,
    this.findImport = findTodoImport,
  });

  final ShownProject shown;
  final WindowController window;
  final TrackerBook tracker;

  /// Finds the file whose tasks a new tracker takes.
  final TodoImportFinder findImport;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: shown,
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = shown.project;
      if (project == null) return TabOfferSaid(title: words.blockNoConsole);
      if (!tracker.canKeep(project)) {
        return TabOfferSaid(
          title: words.trackerWorkingNoTracker,
          children: [
            TabOfferLine(
              projectOf(project) == '/'
                  ? words.trackerNotAtRoot
                  : words.trackerNotAtHome,
            ),
          ],
        );
      }
      return _Offer(
        key: ValueKey(project),
        project: project,
        window: window,
        tracker: tracker,
        findImport: findImport,
      );
    },
  );
}

class _Offer extends StatefulWidget {
  const _Offer({
    super.key,
    required this.project,
    required this.window,
    required this.tracker,
    required this.findImport,
  });

  final String project;
  final WindowController window;
  final TrackerBook tracker;
  final TodoImportFinder findImport;

  @override
  State<_Offer> createState() => _OfferState();
}

class _OfferState extends State<_Offer> {
  /// Why the last start was refused, until the next press.
  String? _refusal;

  @override
  Widget build(BuildContext context) => TrackerStartOffer(
    project: widget.project,
    tracker: widget.tracker,
    chosen: widget.window.layout.todoFiles,
    find: widget.findImport,
    onRefused: (text) {
      // With the tracker made, its blocks take the place of this: the tasks
      // that did not come over are the book's to tell.
      if (!mounted || widget.tracker.hasFolder(widget.project)) return false;
      setState(() => _refusal = text);
      return true;
    },
    builder: (context, start) => TabOfferSaid(
      title: AppLocalizations.of(context)!.trackerWorkingNoTracker,
      children: [
        if (start.missing case final missing?) TabOfferLine(missing),
        TabOfferLine(start.says),
        const SizedBox(height: 14),
        FilledButton.tonal(
          key: const Key('tracker-tab-start'),
          style: tabOfferButton(context),
          onPressed: start.onPressed,
          child: Text(start.label),
        ),
        if (start.why case final why?) TabOfferLine(why),
        if (_refusal case final refusal?)
          TabOfferLine(
            refusal,
            key: const Key('tracker-tab-refused'),
            failed: true,
          ),
      ],
    ),
  );
}
