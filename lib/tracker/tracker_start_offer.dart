import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../console/project_history.dart';
import '../l10n/app_localizations.dart';
import 'todo_file.dart';
import 'tracker_book.dart';
import 'tracker_start.dart';

/// What a [TrackerStartOffer] shows, for its host to draw.
typedef TrackerStart = ({
  /// That the file the owner chose once is not there; null, nothing to say.
  String? missing,

  /// What a tracker is, and which file's tasks go into it.
  String says,

  /// The words of the button.
  String label,

  /// Makes the tracker; null while it cannot be pressed.
  VoidCallback? onPressed,

  /// Why the button cannot be pressed, when that is not a moment's wait.
  String? why,
});

/// The offer to start a tracker for a project that has none: it finds the
/// task file whose open tasks go into it ([find]), and starts it
/// ([startTrackerFrom]). The Backlog block of the panel and the project's
/// page draw it, each in its own way, by [builder].
///
/// Once the tracker's folder is made the host shows the tracker in place of
/// the offer, while its tasks are still on their way. So why a start did not
/// go all the way is told the host, [onRefused], which keeps it on the
/// screen.
///
/// Give it a key of the project.
class TrackerStartOffer extends StatefulWidget {
  const TrackerStartOffer({
    super.key,
    required this.project,
    required this.tracker,
    required this.chosen,
    required this.onRefused,
    required this.builder,
    this.find = findTodoImport,
  });

  /// The project's folder, or that of a worktree of it.
  final String project;

  final TrackerBook tracker;

  /// The task files the owner chose in a build that kept tasks in them, by
  /// their projects (`WindowLayout.todoFiles`).
  final Map<String, String?> chosen;

  /// Hears why a start did not go all the way, or null as one begins, and
  /// answers whether it shows it: tasks that did not come over while the
  /// host was gone are told the book ([TrackerBook.noteRefusal]).
  final bool Function(String? text) onRefused;

  final Widget Function(BuildContext context, TrackerStart start) builder;

  final TodoImportFinder find;

  @override
  State<TrackerStartOffer> createState() => _TrackerStartOfferState();
}

class _TrackerStartOfferState extends State<TrackerStartOffer> {
  /// The project by its main checkout, whose tracker its worktrees share:
  /// the owner's choice of a file is the project's, wherever it is asked.
  late final String _main = projectOf(widget.project);

  /// What was found; null while it is looked for.
  TodoImport? _found;

  var _starting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  /// Looks for the file. A search that fails found none.
  Future<void> _find() async {
    TodoImport found;
    try {
      found = await widget.find(_main, widget.chosen);
    } on Object {
      found = (file: null, missing: null);
    }
    if (mounted) setState(() => _found = found);
  }

  Future<void> _start(String? file) async {
    if (_starting) return;
    final onRefused = widget.onRefused;
    final tracker = widget.tracker;
    final project = widget.project;
    setState(() => _starting = true);
    onRefused(null);
    final refusal = await startTrackerFrom(
      tracker,
      project,
      AppLocalizations.of(context)!,
      file,
    );
    if (refusal != null && !onRefused(refusal.text)) {
      if (refusal.import case final import?) {
        tracker.noteRefusal(project, import);
      }
    }
    if (!mounted) return;
    setState(() => _starting = false);
    // The file may be what refused: gone since it was found.
    unawaited(_find());
  }

  /// [path] from the project's folder: two files of one name in two folders
  /// are told apart.
  String _named(String path) =>
      path.startsWith('$_main/') ? path.substring(_main.length + 1) : path;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tracker,
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final found = _found;
      final file = found?.file;
      final connected = widget.tracker.connected;
      return widget.builder(context, (
        missing: switch (found?.missing) {
          final missing? => words.trackerImportFileMissing(_named(missing)),
          null => null,
        },
        says: file == null
            ? words.projectPageTrackerNone
            : words.projectPageTrackerFrom(_named(file)),
        label: file == null ? words.trackerStart : words.trackerMove,
        onPressed: connected && found != null && !_starting
            ? () => unawaited(_start(file))
            : null,
        why: connected ? null : words.trackerNeedsHelper,
      ));
    },
  );
}
