import '../app/action_log.dart';
import '../tracker/tracker_model.dart'
    show isTrackerTab, sessionChangesTabOf, trackerChangesTabOf, trackerTabOf;

/// [action] over the tab of [path] in the bar over the centre, as the
/// journal tells of it: an item of a tracker by its number, a new one not
/// made yet as such, a file by its kind alone.
Act tabAct(OwnerAction action, String path, {ActBy? by, Enum? place}) {
  // A routine's key is the owner's word: the journal names no routine.
  if (trackerTabOf(path) case (project: _, :final ref)) {
    return Act(
      action,
      by: by,
      place: place,
      what: ActOf.item,
      item: ref.number,
    );
  }
  if (trackerChangesTabOf(path) case (project: _, :final number)) {
    return Act(action, by: by, place: place, what: ActOf.changes, item: number);
  }
  if (sessionChangesTabOf(path) != null) {
    return Act(action, by: by, place: place, what: ActOf.changes);
  }
  return isTrackerTab(path)
      ? Act(action, by: by, place: place, what: ActOf.newItem)
      : Act(action, by: by, place: place, what: ActOf.file, file: path);
}
