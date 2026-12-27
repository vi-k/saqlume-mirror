import 'dart:io';

import '../l10n/app_localizations.dart';
import 'tracker_book.dart';
import 'tracker_import.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart'
    show TrackerImportRefused, trackerRefusalReason, trackerRefusalSaid;

/// Why a start of a tracker did not go all the way: in the owner's words,
/// and when the tracker was made and its tasks did not come over, the
/// refusal itself. Nothing else says that one, so where no view is there to
/// hear it, it goes to the book ([TrackerBook.noteRefusal]).
typedef TrackerStartRefusal = ({String text, TrackerImportRefused? import});

/// Makes [project]'s tracker, and with [todo], the text of its task file,
/// copies the file's open tasks into it ([trackerImportFromTodo]). The file
/// is not changed.
///
/// Answers why it did not go all the way, or null. The import is not atomic:
/// after its refusal the tracker is there, with a part of the tasks, and
/// nothing is retried.
Future<TrackerStartRefusal?> startTracker(
  TrackerBook tracker,
  String project,
  AppLocalizations words, {
  String? todo,
}) async {
  try {
    await tracker.change(project, const TrackerCreate());
  } on Object catch (error) {
    return (
      text: words.trackerStartFailed(trackerRefusalReason(words, error)),
      import: null,
    );
  }
  if (todo == null) return null;
  final import = trackerImportFromTodo(todo);
  if (import.epics.isEmpty && import.tasks.isEmpty) return null;
  try {
    // A part of the press that made the tracker.
    await tracker.change(project, import, pressed: false);
  } on Object catch (error) {
    final refused = TrackerImportRefused(error);
    return (text: trackerRefusalSaid(words, refused), import: refused);
  }
  return null;
}

/// [startTracker] with the tasks of the file at [path], read from the disk,
/// or with none when there is no file. One that cannot be read, or is not
/// UTF-8, makes no tracker.
Future<TrackerStartRefusal?> startTrackerFrom(
  TrackerBook tracker,
  String project,
  AppLocalizations words,
  String? path,
) async {
  String? todo;
  if (path != null) {
    try {
      todo = await File(path).readAsString();
    } on FileSystemException {
      // dart:io says a decode failure so too.
      return (
        text: words.trackerStartFailed(words.trackerFileUnread),
        import: null,
      );
    }
  }
  return startTracker(tracker, project, words, todo: todo);
}
