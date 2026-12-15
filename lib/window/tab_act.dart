import '../app/action_log.dart';
import '../tracker/tracker_model.dart' show isTrackerTab, trackerTabOf;

/// [action] over the tab of [path] in the bar over the centre, as the
/// journal tells of it: an item of a tracker by its number, a new one not
/// made yet as such, a file by its kind alone.
Act tabAct(OwnerAction action, String path, {ActBy? by, Enum? place}) {
  if (trackerTabOf(path) case (project: _, :final number)) {
    return Act(action, by: by, place: place, what: ActOf.item, item: number);
  }
  return isTrackerTab(path)
      ? Act(action, by: by, place: place, what: ActOf.newItem)
      : Act(action, by: by, place: place, what: ActOf.file, file: path);
}
