import 'package:material_ui/material_ui.dart';

import '../console/project_history.dart';
import '../l10n/app_localizations.dart';
import '../tracker/todo_file.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_start_offer.dart';
import 'shown_project.dart';
import 'window_controller.dart';

/// The Tracker tab of a project with no tracker, in place of its blocks: that
/// there is none, and the button that starts one ([TrackerStartOffer]). By
/// the owner's word of 2026-12-27 (task 588), «сделай подпись об отсутствии,
/// добавь кнопку создания трекера». Where none may be kept it says why, and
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
      if (project == null) return _Said(title: words.blockNoConsole);
      if (!tracker.canKeep(project)) {
        return _Said(
          title: words.trackerWorkingNoTracker,
          children: [
            _Line(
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
    builder: (context, start) => _Said(
      title: AppLocalizations.of(context)!.trackerWorkingNoTracker,
      children: [
        if (start.missing case final missing?) _Line(missing),
        _Line(start.says),
        const SizedBox(height: 14),
        FilledButton.tonal(
          key: const Key('tracker-tab-start'),
          style: FilledButton.styleFrom(
            textStyle: Theme.of(context).textTheme.bodySmall,
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: start.onPressed,
          child: Text(start.label),
        ),
        if (start.why case final why?) _Line(why),
        if (_refusal case final refusal?)
          _Line(refusal, key: const Key('tracker-tab-refused'), failed: true),
      ],
    ),
  );
}

/// The tab's words, in the middle of its width and at one height from its
/// top: a line come under the button moves no button from under the pointer.
class _Said extends StatelessWidget {
  const _Said({required this.title, this.children = const []});

  static const _top = 48.0;
  static const _widest = 280.0;

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, _top, 20, 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _widest),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.says, {super.key, this.failed = false});

  final String says;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        says,
        style: theme.textTheme.bodySmall?.copyWith(
          color: failed ? scheme.error : scheme.onSurfaceVariant,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}
