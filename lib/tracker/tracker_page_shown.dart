import 'package:flutter/widgets.dart';

import '../core/model/window_values.dart';
import '../window/project_page_layout.dart';
import 'tracker_book.dart';
import 'tracker_epic_tasks.dart' show trackerPlatesShown;
import 'tracker_model.dart';

/// What the page of item [ref] of [project] is drawn from besides its own
/// state and its answer, compared by `==`: the plates of its project
/// ([trackerPlatesShown]), its own draft and what of its presses is under way.
///
/// The page reads the sessions by the holders its feed names, which only it
/// knows: whoever selects this selects what is known of them too
/// (`windowSessionsKnown`).
Object trackerItemPageShown(
  BuildContext context,
  TrackerBook book,
  String project,
  TrackerRef ref,
  ProjectPageLayout page,
  Map<int, String> steps,
) {
  final tab = trackerTabPath(project, ref);
  final number = ref.number;
  final values = WindowValues.of(context);
  final run = switch (ref) {
    TrackerRoutineKey(:final value) => book.routineLive(project, value),
    TrackerNumber() => null,
  };
  return (
    plates: trackerPlatesShown(
      context,
      book,
      project,
      page,
      // No epic goes by a key: a routine's page has no plates.
      number == null ? values.epicView : page.epicViewIn(values, number),
      steps,
    ),
    known: _trackerKnown(book, project),
    draft: book.draft(tab),
    sending: book.sendingDraftOf(tab),
    words: book.wordsShown(tab),
    asked: book.offersAsked(tab),
    run: (run?.run, run?.paused, run?.pausable, run?.lowered),
    starting: number != null && book.starting(project, number),
    canEnd: number != null && book.canEnd(project, number),
    wrappingUp: number != null && book.wrappingUp(project, number),
  );
}

/// What the page [path] of a new item of [project] is drawn from besides
/// what is typed in it.
Object trackerNewPageShown(TrackerBook book, String project, String path) =>
    (known: _trackerKnown(book, project), sending: book.sendingDraftOf(path));

/// What the page of [project] draws of its tracker: whether it has one or may
/// have, and its list, with its order of work.
Object projectTrackerShown(TrackerBook book, String project) => (
  has: book.hasFolder(project),
  may: book.canKeep(project),
  list: book.list(project),
  connected: book.connected,
);

/// The tracker of [project] as read now: none of these is ever changed, a new
/// one comes in its place.
Object _trackerKnown(TrackerBook book, String project) => (
  list: book.list(project),
  archive: book.archive(project),
  problem: book.archiveProblem(project),
  reading: book.archiveReading(project),
  directory: book.directory,
  connected: book.connected,
);
