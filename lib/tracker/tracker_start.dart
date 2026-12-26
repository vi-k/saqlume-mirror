import 'dart:io';

import '../l10n/app_localizations.dart';
import 'tracker_book.dart';
import 'tracker_import.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerRefusalReason;

/// Makes [project]'s tracker, and with [todo], the text of its task file,
/// copies the file's open tasks into it ([trackerImportFromTodo]). The file
/// is not changed.
///
/// Answers why it did not go all the way, in the owner's words, or null. The
/// import is not atomic: after its refusal the tracker is there, with a part
/// of the tasks, and nothing is retried.
Future<String?> startTracker(
  TrackerBook tracker,
  String project,
  AppLocalizations words, {
  String? todo,
}) async {
  try {
    await tracker.change(project, const TrackerCreate());
  } on Object catch (error) {
    return words.todoTrackerStartFailed(trackerRefusalReason(words, error));
  }
  if (todo == null) return null;
  final import = trackerImportFromTodo(todo);
  if (import.epics.isEmpty && import.tasks.isEmpty) return null;
  try {
    // A part of the press that made the tracker.
    await tracker.change(project, import, pressed: false);
  } on Object catch (error) {
    return words.todoTrackerImportFailed(trackerRefusalReason(words, error));
  }
  return null;
}

/// [startTracker] with the tasks of the file at [path], read from the disk,
/// or with none when there is no file. One that cannot be read, or is not
/// UTF-8, makes no tracker.
Future<String?> startTrackerFrom(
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
      return words.todoTrackerStartFailed(words.todoTrackerFileUnread);
    }
  }
  return startTracker(tracker, project, words, todo: todo);
}
